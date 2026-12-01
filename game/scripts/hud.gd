extends CanvasLayer
class_name ExpeditionHUD
const SurvivalGauge = preload("res://scripts/survival_gauge.gd")
const InventoryView = preload("res://scripts/inventory_view.gd")
const TitleView = preload("res://scripts/title_view.gd")
const GameplayBacking = preload("res://scripts/gameplay_hud.gd")
const FieldUI = preload("res://scripts/field_ui.gd")
const ItemArt = preload("res://scripts/item_art.gd")

signal action(command: String, payload: Variant)

const INK = FieldUI.IVORY
const SOFT = FieldUI.MUTED
const GOLD = FieldUI.BRASS
const PANEL = FieldUI.PAPER
var root: Control
var modal: PanelContainer
var modal_title: Label
var modal_text: Label
var modal_notice: Label
var modal_rows: VBoxContainer
var message: Label
var prompt: Label
var objective: Label
var compass: Label
var status: Label
var hint: Label
var progress: ProgressBar
var progress_label: Label
var debug_text: Label
var navigation: Label
var crosshair: Label
var preview_status: Label
var building_bar: PanelContainer
var building_label: Label
var forecast_panel: PanelContainer
var forecast_label: Label
var map_view: Control
var inventory_view: Control
var inventory_dimmer: ColorRect
var title_view: Control
var modal_column: VBoxContainer
var modal_grain:TextureRect
var modal_kind = ""
var modal_close:Button
var toast_time = 0.0
var building_enabled = false
var bars: Dictionary = {}
var stat_labels: Dictionary = {}
var vitals: HBoxContainer
var vehicle_panel: PanelContainer
var fuel_meter: ProgressBar
var world_panels: Array[Control] = []
var release_button: Button
var gameplay_backing:Control
var location_panel:PanelContainer
var task_panel:PanelContainer
var vehicle_heading:Label
var vehicle_speed:Label
var _world_hud_enabled:=true
var _vehicle_relevant:=false
var _driving_context:=false
var _at_base_context:=true

class MapPlot extends Control:
	signal destination_clicked(key: String)
	var locations: Dictionary = {}
	var roads: Array = []
	var player_pos := Vector3.ZERO
	var vehicle_pos := Vector3.ZERO
	var selected_target := ""
	var winch_cleared := false
	var route_points: Array = []
	var planned_route := false
	var font: Font
	var world_bounds := Rect2(-850,-1850,1800,2150)
	const DESTINATIONS := ["base","A","B","C","recovery","cache"]
	const LABELS := {"base":"家","A":"A 仓库","B":"B 维修站","C":"C 工业场","recovery":"回收点","cache":"遗留物资"}

	func update_bounds() -> void:
		var points: Array[Vector3] = [player_pos,vehicle_pos]
		for value in locations.values():
			if value is Vector3: points.append(value)
		for road in roads:
			if road is Array or road is PackedVector3Array:
				for point in road:
					if point is Vector3: points.append(point)
		var low := Vector2(points[0].x,points[0].z)
		var high := low
		for point in points:
			low=low.min(Vector2(point.x,point.z))
			high=high.max(Vector2(point.x,point.z))
		var span := (high-low).max(Vector2(160,160))
		var center := (low+high)*0.5
		world_bounds=Rect2(center-span*0.5-Vector2(100,100),span+Vector2(200,200))
		queue_redraw()

	func plot_rect() -> Rect2:
		return Rect2(Vector2(24,26),Vector2(maxf(32,size.x-48),maxf(32,size.y-74)))

	func to_map(point:Vector3)->Vector2:
		var area := plot_rect()
		var scale_factor := minf(area.size.x/world_bounds.size.x,area.size.y/world_bounds.size.y)
		var fitted_size := world_bounds.size*scale_factor
		return area.position+(area.size-fitted_size)*0.5+(Vector2(point.x,point.z)-world_bounds.position)*scale_factor

	func projected_roads()->Array[PackedVector2Array]:
		var lines: Array[PackedVector2Array] = []
		for road in roads:
			if not (road is Array or road is PackedVector3Array): continue
			var line := PackedVector2Array()
			for point in road:
				if point is Vector3: line.append(to_map(point))
			if line.size()>1: lines.append(line)
		return lines

	func hit_destination(point:Vector2)->String:
		var nearest := ""
		var best := 22.0 # 44px hit diameter; equivalent destination buttons never overlap.
		for key in DESTINATIONS:
			if not locations.get(key) is Vector3: continue
			var distance := point.distance_to(to_map(locations[key]))
			if distance<best:
				best=distance
				nearest=key
		return nearest

	func _gui_input(event:InputEvent)->void:
		if event is InputEventMouseMotion:
			mouse_default_cursor_shape=Control.CURSOR_POINTING_HAND if hit_destination(event.position)!="" else Control.CURSOR_ARROW
		if event is InputEventMouseButton and event.pressed and event.button_index==MOUSE_BUTTON_LEFT:
			var target := hit_destination(event.position)
			if target!="":
				destination_clicked.emit(target)
				accept_event()

	func _draw()->void:
		draw_rect(Rect2(Vector2.ZERO,size),Color("#102025"))
		var area := plot_rect()
		for i in range(1,8):
			var t := float(i)/8.0
			draw_line(area.position+Vector2(area.size.x*t,0),area.position+Vector2(area.size.x*t,area.size.y),Color(0.5,0.65,0.6,0.10))
			draw_line(area.position+Vector2(0,area.size.y*t),area.position+Vector2(area.size.x,area.size.y*t),Color(0.5,0.65,0.6,0.10))
		for line in projected_roads():
			draw_polyline(line,Color("#34484a"),7,true)
			draw_polyline(line,Color("#b4b09a"),3,true)
		if route_points.size()>1:
			var line := PackedVector2Array()
			for point in route_points: line.append(to_map(point))
			draw_polyline(line,Color("#e0b878"),4,true)
		elif not planned_route and locations.get(selected_target) is Vector3:
			draw_dashed_line(to_map(player_pos),to_map(locations[selected_target]),Color("#e0b878"),1.5,6,true)
		for key in DESTINATIONS:
			if not locations.get(key) is Vector3: continue
			var p := to_map(locations[key])
			if key==selected_target: draw_arc(p,12,0,TAU,32,Color("#f2cb8d"),2,true)
			draw_circle(p,6,Color("#e0b878"))
			draw_circle(p,2,Color("#102025"))
			var caption: String = LABELS[key]
			var offset := Vector2(11,-8)
			if key=="recovery": offset=Vector2(-60,23)
			elif key=="base": offset=Vector2(12,-14)
			elif key=="cache": offset=Vector2(11,24)
			var label_pos := p+offset
			label_pos.x=clampf(label_pos.x,4,maxf(4,size.x-font.get_string_size(caption,HORIZONTAL_ALIGNMENT_LEFT,-1,15).x-4))
			label_pos.y=clampf(label_pos.y,18,size.y-39)
			draw_string(font,label_pos,caption,HORIZONTAL_ALIGNMENT_LEFT,-1,15,Color("#eeeadd"))
		if locations.get("winch") is Vector3:
			var wp := to_map(locations.winch)
			var diamond := PackedVector2Array([wp+Vector2(0,-7),wp+Vector2(7,0),wp+Vector2(0,7),wp+Vector2(-7,0),wp+Vector2(0,-7)])
			draw_polyline(diamond,Color("#94c5b7") if winch_cleared else Color("#e0b878"),2,true)
			if not winch_cleared: draw_line(wp-Vector2(5,5),wp+Vector2(5,5),Color("#e0b878"),2,true)
		var vp := to_map(vehicle_pos)
		draw_rect(Rect2(vp-Vector2(6,6),Vector2(12,12)),Color("#8ccad2"),false,2)
		var pp := to_map(player_pos)
		draw_circle(pp,5,Color.WHITE)
		draw_line(pp-Vector2(8,0),pp+Vector2(8,0),Color.WHITE,1,true)
		draw_line(pp-Vector2(0,8),pp+Vector2(0,8),Color.WHITE,1,true)
		draw_string(font,Vector2(12,19),"北 ↑",HORIZONTAL_ALIGNMENT_LEFT,-1,15,Color("#b2c1c2"))
		draw_string(font,Vector2(12,size.y-22),"⊙ 你   □ 工程车   金线：已知道路行程",HORIZONTAL_ALIGNMENT_LEFT,-1,14,Color("#b2c1c2"))
		if roads.is_empty(): draw_string(font,Vector2(12,size.y-5),"未提供道路数据",HORIZONTAL_ALIGNMENT_LEFT,-1,13,Color("#b2c1c2"))

class RegionMap extends VBoxContainer:
	signal navigate_requested(key:String)
	var player_pos := Vector3.ZERO
	var vehicle_pos := Vector3.ZERO
	var locations: Dictionary = {}
	var roads: Array = []
	var site_states: Dictionary = {}
	var trip_info: Dictionary = {}
	var selected_target := ""
	var winch_cleared := false
	var font: Font
	var plot: MapPlot
	var destination_buttons: Dictionary = {}
	var destination_list: VBoxContainer
	var detail: Label
	var confirm: Button
	var shortcut_status: Label
	var button_group: ButtonGroup
	const DESTINATIONS := ["base","A","B","C","recovery","cache"]
	const NAMES := {"base":"养护站 · 家","A":"A · 近镇仓库","B":"B · 山坡维修站","C":"C · 旧工业场","recovery":"近郊回收点","cache":"遗留物资"}
	const SHORT_NAMES := {"base":"养护站","A":"A 仓库","B":"B 维修站","C":"C 工业场","recovery":"近郊回收","cache":"遗留物资"}

	func _make_label(text:String,parent:Node,size_px:int=16)->Label:
		var item := Label.new()
		item.text=text
		item.add_theme_font_size_override("font_size",size_px)
		item.mouse_filter=Control.MOUSE_FILTER_IGNORE
		parent.add_child(item)
		return item

	func ensure_ui()->void:
		if plot: return
		add_theme_constant_override("separation",8)
		var body := HBoxContainer.new()
		body.add_theme_constant_override("separation",16)
		add_child(body)
		plot=MapPlot.new()
		plot.font=font
		plot.custom_minimum_size=Vector2(420,350)
		plot.size_flags_horizontal=Control.SIZE_EXPAND_FILL
		plot.size_flags_vertical=Control.SIZE_EXPAND_FILL
		plot.mouse_filter=Control.MOUSE_FILTER_STOP
		body.add_child(plot)
		plot.destination_clicked.connect(select_destination)
		var sidebar := VBoxContainer.new()
		sidebar.custom_minimum_size.x=268
		sidebar.add_theme_constant_override("separation",6)
		body.add_child(sidebar)
		_make_label("目的地  ·  Tab / 方向键选择",sidebar,15)
		destination_list=VBoxContainer.new()
		destination_list.add_theme_constant_override("separation",4)
		sidebar.add_child(destination_list)
		shortcut_status=_make_label("",sidebar,15)
		shortcut_status.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
		detail=_make_label("",self,16)
		detail.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
		detail.custom_minimum_size.y=68
		confirm=Button.new()
		confirm.custom_minimum_size.y=46
		confirm.focus_mode=Control.FOCUS_ALL
		confirm.mouse_default_cursor_shape=Control.CURSOR_POINTING_HAND
		add_child(confirm)
		confirm.pressed.connect(_confirm_navigation)

	func configure(new_locations:Dictionary,new_player:Vector3,new_vehicle:Vector3,new_roads:Array,new_states:Dictionary,target:String,cleared:bool,new_trip_info:Dictionary={})->void:
		ensure_ui()
		locations=new_locations.duplicate(true)
		roads=new_roads.duplicate(true)
		site_states=new_states.duplicate(true)
		trip_info=new_trip_info.duplicate(true)
		player_pos=new_player
		vehicle_pos=new_vehicle
		winch_cleared=cleared
		for child in destination_list.get_children():
			destination_list.remove_child(child)
			child.queue_free()
		destination_buttons.clear()
		button_group=ButtonGroup.new()
		for key in DESTINATIONS:
			if not locations.get(key) is Vector3: continue
			var item := Button.new()
			item.custom_minimum_size=Vector2(268,44)
			item.add_theme_font_size_override("font_size",16)
			item.add_theme_color_override("font_pressed_color",Color("#f2cb8d"))
			item.toggle_mode=true
			item.button_group=button_group
			item.focus_mode=Control.FOCUS_ALL
			item.alignment=HORIZONTAL_ALIGNMENT_LEFT
			item.mouse_default_cursor_shape=Control.CURSOR_POINTING_HAND
			destination_list.add_child(item)
			destination_buttons[key]=item
			item.pressed.connect(select_destination.bind(key))
		plot.locations=locations
		plot.roads=roads
		plot.player_pos=player_pos
		plot.vehicle_pos=vehicle_pos
		plot.winch_cleared=winch_cleared
		plot.update_bounds()
		shortcut_status.visible=locations.has("winch")
		shortcut_status.text="捷径：已清理" if winch_cleared else "捷径：未清理 · 需绞盘"
		selected_target=target if destination_buttons.has(target) else ""
		refresh_selection()
		focus_initial.call_deferred()

	func core_status(key:String)->String:
		if not site_states.get(key) is Dictionary: return "状态未提供"
		var data: Dictionary = site_states[key]
		if bool(data.get("unique_taken",false)): return "已搬走"
		return "待装车" if bool(data.get("prepared",false)) else "待拆卸"

	func remaining_text(key:String)->String:
		if not site_states.get(key) is Dictionary or not site_states[key].get("remaining") is Dictionary:
			return "剩余物资：未提供明细"
		var remaining: Dictionary = site_states[key].remaining
		var names := {"S":"废金属","M":"机械件","E":"电气件","P":"建材包","F":"燃料"}
		var parts: PackedStringArray = []
		for resource in ["S","M","E","P","F"]:
			var amount: Variant = remaining.get(resource,0)
			if (amount is int or amount is float) and float(amount)>0:
				parts.append("%s %s"%[names[resource],str(amount)])
		return "剩余物资："+(" · ".join(parts) if not parts.is_empty() else "已取空")

	func target_status(key:String)->String:
		if key in ["A","B","C"]: return "核心设备："+core_status(key)+"\n"+remaining_text(key)
		if key=="base": return "返家整备：卸货、制作与休整"
		if key=="recovery": return "近郊应急回收点\n"+remaining_text(key)
		if key=="cache": return "撤回时遗留的物资\n"+remaining_text(key)
		return ""

	func distance_to_target(key:String)->float:
		if not locations.get(key) is Vector3: return 0.0
		var destination: Vector3 = locations[key]
		return Vector2(player_pos.x,player_pos.z).distance_to(Vector2(destination.x,destination.z))

	func refresh_selection()->void:
		for key in destination_buttons:
			var item: Button = destination_buttons[key]
			item.set_pressed_no_signal(key==selected_target)
			var suffix := " · "+core_status(key) if key in ["A","B","C"] else ""
			item.text=("选中 " if key==selected_target else "")+SHORT_NAMES[key]+suffix
			item.tooltip_text=NAMES[key]+"\n"+target_status(key)
		plot.selected_target=selected_target
		plot.route_points=[]
		plot.planned_route=trip_info.get(selected_target) is Dictionary
		if trip_info.get(selected_target) is Dictionary:
			plot.route_points=trip_info[selected_target].route.get("points",[])
		plot.queue_redraw()
		confirm.disabled=selected_target==""
		if selected_target=="":
			detail.text="请选择地图上的地点或右侧目的地。\n实线为实际道路；选中后的虚线仅表示方位，不提供路线规划。"
			confirm.text="先选择目的地"
		else:
			var distance := distance_to_target(selected_target)
			var distance_label := "%.2f km"%(distance/1000.0) if distance>=1000 else "%d m"%roundi(distance)
			detail.text="已选：%s  ·  直线距离 %s（非规划路线）\n%s"%[NAMES[selected_target],distance_label,target_status(selected_target)]
			if trip_info.get(selected_target) is Dictionary:
				detail.text=route_description(selected_target)+"\n"+target_status(selected_target)
			confirm.text="开始导航至 "+NAMES[selected_target]

	func route_description(key:String)->String:
		var trip:Dictionary=trip_info[key]
		var route:Dictionary=trip.route
		var estimate:Dictionary=trip.estimate
		var title="%s · 从工程车出发：已知道路 %dm"%[NAMES[key],roundi(route.get("road_distance_m",0.0))]
		if not estimate.get("fuel_estimate_available",false):
			var reason="离路接近段 %dm 未探明"%roundi(route.get("unknown_access_distance_m",0.0)) if route.get("road_reachable",false) else "两端道路未连通"
			return title+"\n"+reason+"；完整耗油无法估算。\n金线仅示已知路段；导航方位并非可通行路线。"
		var low=float(estimate.get("fuel_min",0.0))
		var high=float(estimate.get("fuel_max",0.0))
		var fuel=float(trip_info.get("fuel",0.0))
		var budget=" · 燃料偏低" if fuel<high else ""
		return title+" / 接近 %dm\n约 %.1f–%.1f 分钟 · 耗油 %.1f–%.1f / 现有 %.1f%s\n按车速 8–12m/s；未含坡度、停车、怠速、作业和绕行，不保证续航。"%[roundi(route.get("offroad_distance_m",0.0)),estimate.total_minutes_min,estimate.total_minutes_max,low,high,fuel,budget]

	func select_destination(key:String)->void:
		if not destination_buttons.has(key): return
		selected_target=key
		refresh_selection()

	func _confirm_navigation()->void:
		if destination_buttons.has(selected_target): navigate_requested.emit(selected_target)

	func focus_initial()->void:
		if not is_visible_in_tree(): return
		if destination_buttons.has(selected_target): destination_buttons[selected_target].grab_focus()
		elif not destination_buttons.is_empty(): destination_buttons.values()[0].grab_focus()

	func to_map(point:Vector3)->Vector2:
		return plot.to_map(point)

func setup() -> void:
	layer=10
	root=Control.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter=Control.MOUSE_FILTER_IGNORE
	add_child(root)
	var theme=Theme.new()
	var font=SystemFont.new()
	font.font_names=PackedStringArray(["Microsoft YaHei UI","Microsoft YaHei","Noto Sans CJK SC"])
	theme.default_font=font
	theme.default_font_size=19
	FieldUI.apply_theme(theme)
	root.theme=theme
	gameplay_backing=GameplayBacking.new()
	gameplay_backing.name="GameplaySoftBacking"
	root.add_child(gameplay_backing)
	gameplay_backing.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var top=hud_plate(Vector2(46,24),Vector2(350,80))
	location_panel=top
	var topbox=vbox(top)
	topbox.add_theme_constant_override("separation",10)
	compass=label("养护站",26,topbox)
	status=label("晴冷  −6°C  ·  风 3m/s",16,topbox,SOFT)
	status.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	navigation=label("",17,root,Color("#d7dfe7"))
	place(navigation,Control.PRESET_CENTER_TOP,Vector2(-195,32),Vector2(390,48))
	navigation.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	var release_pointer=Button.new()
	release_button=release_pointer
	release_pointer.text="F8  暂停 / 释放鼠标"
	release_pointer.add_theme_font_size_override("font_size",16)
	release_pointer.custom_minimum_size=Vector2(216,44)
	release_pointer.mouse_default_cursor_shape=Control.CURSOR_POINTING_HAND
	for state in ["normal","hover","pressed"]:
		var compact_style=FieldUI.button_style(state,true)
		if state=="normal":compact_style.bg_color=Color(0.07,0.085,0.11,0.78)
		release_pointer.add_theme_stylebox_override(state,compact_style)
	root.add_child(release_pointer)
	place(release_pointer,Control.PRESET_BOTTOM_RIGHT,Vector2(-248,-62),Vector2(216,44))
	release_pointer.pressed.connect(func():action.emit("mouse_release",null))
	preview_status=label("",16,root,Color("#d9ad74"))
	place(preview_status,Control.PRESET_TOP_LEFT,Vector2(46,116),Vector2(520,26))
	preview_status.hide()
	navigation.horizontal_alignment=HORIZONTAL_ALIGNMENT_CENTER
	var objective_panel=hud_plate(Vector2(-344,28),Vector2(310,122))
	task_panel=objective_panel
	place(objective_panel,Control.PRESET_TOP_RIGHT,Vector2(-344,28),Vector2(310,122))
	var obox=vbox(objective_panel)
	obox.add_theme_constant_override("separation",12)
	label("远征目标",16,obox,GOLD)
	objective=label("准备第一次探索",20,obox)
	objective.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	vitals=HBoxContainer.new()
	vitals.name="SurvivalVitals"
	vitals.add_theme_constant_override("separation",12)
	vitals.mouse_filter=Control.MOUSE_FILTER_IGNORE
	root.add_child(vitals)
	place(vitals,Control.PRESET_BOTTOM_LEFT,Vector2(40,-145),Vector2(508,88))
	for item in [["health","生命"],["warmth","体温"],["food","食物"],["water","饮水"],["energy","体力"]]:
		var gauge=SurvivalGauge.new()
		vitals.add_child(gauge)
		gauge.configure(item[0],item[1],font)
		bars[item[0]]=gauge
	hint=label("WASD 移动  ·  鼠标观察  ·  E 交互  ·  M 地图",16,root,SOFT)
	place(hint,Control.PRESET_BOTTOM_LEFT,Vector2(40,-33),Vector2(760,26))
	vehicle_panel=hud_plate(Vector2(-304,-198),Vector2(272,116))
	place(vehicle_panel,Control.PRESET_BOTTOM_RIGHT,Vector2(-304,-198),Vector2(272,116))
	var infobox=vbox(vehicle_panel)
	infobox.add_theme_constant_override("separation",5)
	var vehicle_title=HBoxContainer.new()
	infobox.add_child(vehicle_title)
	vehicle_heading=label("工程车",16,vehicle_title,GOLD)
	vehicle_heading.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	vehicle_speed=label("",24,vehicle_title)
	var fuel_label=label("燃料   60.0 / 80",18,infobox)
	stat_labels["vehicle"]=fuel_label
	fuel_meter=ProgressBar.new()
	fuel_meter.custom_minimum_size=Vector2(264,4)
	fuel_meter.max_value=80
	fuel_meter.show_percentage=false
	fuel_meter.mouse_filter=Control.MOUSE_FILTER_IGNORE
	var fuel_bg=StyleBoxFlat.new()
	fuel_bg.bg_color=Color(0.72,0.72,0.64,0.18)
	var fuel_fill=StyleBoxFlat.new()
	fuel_fill.bg_color=Color("#c9c3ad")
	fuel_meter.add_theme_stylebox_override("background",fuel_bg)
	fuel_meter.add_theme_stylebox_override("fill",fuel_fill)
	infobox.add_child(fuel_meter)
	stat_labels["cargo"]=label("货舱   3.0 / 120 kg",16,infobox,SOFT)
	vehicle_panel.hide()
	forecast_panel=hud_plate(Vector2(40,-213),Vector2(650,50))
	place(forecast_panel,Control.PRESET_BOTTOM_LEFT,Vector2(40,-213),Vector2(650,50))
	forecast_panel.mouse_filter=Control.MOUSE_FILTER_IGNORE
	forecast_label=label("",16,forecast_panel,SOFT)
	forecast_label.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	forecast_panel.hide()
	world_panels=[top,objective_panel,vitals,hint,navigation]
	message=label("",20,root,INK)
	place(message,Control.PRESET_CENTER_TOP,Vector2(-350,166),Vector2(700,58))
	message.horizontal_alignment=HORIZONTAL_ALIGNMENT_CENTER
	message.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	prompt=FieldUI.InteractionPrompt.new()
	root.add_child(prompt)
	prompt.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	place(prompt,Control.PRESET_CENTER,Vector2(-340,75),Vector2(680,74))
	prompt.horizontal_alignment=HORIZONTAL_ALIGNMENT_CENTER
	crosshair=label("·",30,root)
	place(crosshair,Control.PRESET_CENTER,Vector2(-6,-22),Vector2(18,34))
	progress=ProgressBar.new()
	place(progress,Control.PRESET_CENTER,Vector2(-190,132),Vector2(380,10))
	progress.show_percentage=false
	var progress_track=StyleBoxFlat.new()
	progress_track.bg_color=Color(0.035,0.055,0.06,0.82)
	progress_track.set_corner_radius_all(3)
	var progress_fill=StyleBoxFlat.new()
	progress_fill.bg_color=Color("#d4c5a3")
	progress_fill.set_corner_radius_all(3)
	progress.add_theme_stylebox_override("background",progress_track)
	progress.add_theme_stylebox_override("fill",progress_fill)
	root.add_child(progress)
	progress.hide()
	progress_label=label("",17,root)
	place(progress_label,Control.PRESET_CENTER,Vector2(-240,151),Vector2(480,32))
	progress_label.horizontal_alignment=HORIZONTAL_ALIGNMENT_CENTER
	debug_text=label("",15,root,SOFT)
	debug_text.position=Vector2(30,124)
	debug_text.hide()
	inventory_dimmer=ColorRect.new()
	inventory_dimmer.name="InventoryBackdrop"
	inventory_dimmer.color=Color(0.015,0.025,0.03,0.72)
	inventory_dimmer.mouse_filter=Control.MOUSE_FILTER_IGNORE
	inventory_dimmer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.add_child(inventory_dimmer)
	inventory_dimmer.hide()
	modal=panel(root,Vector2(-420,-330),Vector2(840,660))
	place(modal,Control.PRESET_CENTER,Vector2(-420,-330),Vector2(840,660))
	modal_grain=TextureRect.new()
	modal_grain.texture=FieldUI.paper_texture()
	modal_grain.stretch_mode=TextureRect.STRETCH_TILE
	modal_grain.expand_mode=TextureRect.EXPAND_IGNORE_SIZE
	modal_grain.mouse_filter=Control.MOUSE_FILTER_IGNORE
	modal.add_child(modal_grain)
	var column=vbox(modal)
	modal_column=column
	var header=HBoxContainer.new()
	column.add_child(header)
	modal_title=label("",28,header)
	modal_title.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	modal_close=button("关闭  Esc",header)
	modal_close.pressed.connect(func(): action.emit("close",null))
	modal_text=label("",17,column,SOFT)
	modal_text.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	var scroll=ScrollContainer.new()
	scroll.size_flags_vertical=Control.SIZE_EXPAND_FILL
	column.add_child(scroll)
	modal_rows=VBoxContainer.new()
	modal_rows.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	modal_rows.add_theme_constant_override("separation",9)
	scroll.add_child(modal_rows)
	# Action feedback lives inside the menu, after the scrolling content.
	# A world-space toast drawn behind this panel is effectively unreadable.
	modal_notice=label("",17,column,Color("#d9ad74"))
	modal_notice.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	modal_notice.hide()
	modal.hide()
	building_bar=panel(root,Vector2(-470,-200),Vector2(940,76))
	place(building_bar,Control.PRESET_CENTER_BOTTOM,Vector2(-470,-210),Vector2(940,76))
	var buildrow=HBoxContainer.new()
	buildrow.add_theme_constant_override("separation",8)
	building_bar.add_child(buildrow)
	for item in [["floor","地板"],["wall","墙"],["door","门框"],["roof","屋顶"],["post","立柱"],["remove","拆除"]]:
		var btn=button(item[1],buildrow)
		btn.size_flags_horizontal=Control.SIZE_EXPAND_FILL
		btn.pressed.connect(func():action.emit("build_kind",item[0]))
	var leave=button("退出建造",buildrow)
	leave.pressed.connect(func():action.emit("build_end",null))
	building_bar.hide()
	building_label=label("",20,root,GOLD)
	building_label.set_anchors_preset(Control.PRESET_TOP_LEFT)
	building_label.position=Vector2(30,165)
	building_label.hide()
	map_view=RegionMap.new()
	map_view.font=font
	map_view.custom_minimum_size=Vector2(760,440)
	map_view.mouse_filter=Control.MOUSE_FILTER_IGNORE
	root.add_child(map_view)
	map_view.navigate_requested.connect(func(key:String):action.emit("navigate",key))
	map_view.hide()
	inventory_view=InventoryView.new()
	inventory_view.name="InventoryView"
	root.add_child(inventory_view)
	inventory_view.action.connect(func(command:String,payload:Variant):action.emit(command,payload))
	inventory_view.hide()
	title_view=TitleView.new()
	title_view.name="TitleView"
	title_view.hide()
	modal.add_child(title_view)
	title_view.action.connect(func(command:String,payload:Variant):action.emit(command,payload))
	var heading_font:=font.duplicate() as SystemFont
	heading_font.font_weight=600
	compass.add_theme_font_override("font",heading_font)
	objective.add_theme_font_override("font",heading_font)
	for readout:Label in [compass,status,objective,navigation,hint,message,forecast_label,vehicle_heading,vehicle_speed,stat_labels.vehicle,stat_labels.cargo,preview_status]:
		readout.add_theme_constant_override("outline_size",0)
		readout.add_theme_color_override("font_shadow_color",Color(0.015,0.025,0.02,0.62))
		readout.add_theme_constant_override("shadow_offset_x",1)
		readout.add_theme_constant_override("shadow_offset_y",1)
		readout.add_theme_constant_override("shadow_outline_size",0)
	gameplay_backing.configure([[location_panel],[task_panel],[vitals,forecast_panel,hint],[vehicle_panel,release_button]],task_panel)
	root.resized.connect(func():gameplay_backing.queue_redraw.call_deferred())

func set_world_context(driving:bool,vehicle_distance:float,at_base:bool,speed_kmh:float)->void:
	_driving_context=driving
	_at_base_context=at_base
	if driving:
		_vehicle_relevant=true
	elif is_finite(vehicle_distance):
		if vehicle_distance<=10.0:_vehicle_relevant=true
		elif vehicle_distance>=12.0:_vehicle_relevant=false
	vehicle_speed.visible=driving
	vehicle_speed.text="%d km/h"%roundi(absf(speed_kmh)) if driving and is_finite(speed_kmh) else ""
	vehicle_panel.visible=_world_hud_enabled and _vehicle_relevant

func world_context_snapshot()->Dictionary:
	return {"driving":_driving_context,"at_base":_at_base_context,"vehicle_relevant":_vehicle_relevant,"vehicle_visible":vehicle_panel.is_visible_in_tree(),"speed":vehicle_speed.text}

func blocks_world_pointer(viewport_position:Vector2)->bool:
	# Test this event's position, not GUI hover state from the preceding event.
	for child in root.get_children():
		if child is Control and child.is_visible_in_tree() and child.mouse_filter!=Control.MOUSE_FILTER_IGNORE:
			var local_position=child.get_global_transform_with_canvas().affine_inverse()*viewport_position
			if Rect2(Vector2.ZERO,child.size).has_point(local_position):return true
	return false

func set_preview_seconds(seconds:int)->void:
	preview_status.text="远程预览 · %d 秒后自动关闭 · 存档副本"%seconds
	preview_status.show()
	_style_preview_for_title(modal_kind=="title" and title_view.visible,modal.visible)
	debug_text.add_theme_font_size_override("font_size",13)
	debug_text.position=Vector2(32,132)

func style(color:Color,radius:int=0,border:int=0,border_color:Color=Color.TRANSPARENT)->StyleBoxFlat:
	var s=StyleBoxFlat.new()
	s.bg_color=color
	s.set_corner_radius_all(radius)
	s.set_border_width_all(border)
	s.border_color=border_color
	s.content_margin_left=18
	s.content_margin_right=18
	s.content_margin_top=12
	s.content_margin_bottom=12
	return s

func place(c:Control,preset:int,pos:Vector2,dimensions:Vector2)->void:
	c.set_anchors_preset(preset)
	c.offset_left=pos.x
	c.offset_top=pos.y
	c.offset_right=pos.x+dimensions.x
	c.offset_bottom=pos.y+dimensions.y

func panel(parent:Node,pos:Vector2,dimensions:Vector2)->PanelContainer:
	var p=PanelContainer.new()
	p.add_theme_stylebox_override("panel",FieldUI.panel_style())
	parent.add_child(p)
	p.position=pos
	p.size=dimensions
	return p

func hud_plate(pos:Vector2,dimensions:Vector2)->PanelContainer:
	var p=panel(root,pos,dimensions)
	p.add_theme_stylebox_override("panel",StyleBoxEmpty.new())
	p.mouse_filter=Control.MOUSE_FILTER_IGNORE
	return p

func _set_world_hud_visible(enabled:bool)->void:
	_world_hud_enabled=enabled
	for control in world_panels:control.visible=enabled
	vehicle_panel.visible=enabled and _vehicle_relevant

func _process(delta:float)->void:
	for gauge in bars.values():gauge.advance(delta,modal.visible or building_enabled)

func vbox(parent:Node)->VBoxContainer:
	var v=VBoxContainer.new()
	v.add_theme_constant_override("separation",8)
	parent.add_child(v)
	return v

func label(text:String,font_size:int,parent:Node,color:Color=INK)->Label:
	var l=Label.new()
	l.text=text
	l.add_theme_font_size_override("font_size",font_size)
	l.add_theme_color_override("font_color",color)
	l.mouse_filter=Control.MOUSE_FILTER_IGNORE
	parent.add_child(l)
	return l

func button(text:String,parent:Node)->Button:
	var b=Button.new()
	b.text=text
	b.custom_minimum_size.y=46
	b.mouse_default_cursor_shape=Control.CURSOR_POINTING_HAND
	parent.add_child(b)
	return b

func show_panel(kind:String,title:String,description:String,rows:Array) -> void:
	title_view.hide()
	modal_column.show()
	modal_grain.show()
	_style_preview_for_title(false,true)
	inventory_dimmer.hide()
	modal.add_theme_stylebox_override("panel",FieldUI.panel_style())
	place(modal,Control.PRESET_CENTER,Vector2(-420,-330),Vector2(840,660))
	if kind=="confirm":
		var dimensions:=Vector2(minf(600,root.size.x-40),minf(244,root.size.y-40))
		place(modal,Control.PRESET_CENTER,-dimensions*0.5,dimensions)
	modal_kind=kind
	modal_close.visible=kind not in ["title","loading"]
	modal_title.text=title
	modal_text.text=description
	for child in modal_rows.get_children():
		modal_rows.remove_child(child)
		if child!=map_view and child!=inventory_view: child.queue_free()
		else:
			root.add_child(child)
			child.hide()
	var action_grid:GridContainer
	var confirm_actions:HBoxContainer
	var cancel_button:Button
	for row in rows:
		if row.has("tabs") or row.has("heading") or row.has("text"):action_grid=null
		if row.has("tabs"):
			var tabrow=HBoxContainer.new()
			tabrow.add_theme_constant_override("separation",7)
			modal_rows.add_child(tabrow)
			for spec in row.tabs:
				var tab=button(spec.label,tabrow)
				tab.add_theme_font_size_override("font_size",16)
				tab.size_flags_horizontal=Control.SIZE_EXPAND_FILL
				tab.toggle_mode=true
				tab.button_pressed=spec.payload==row.get("selected","")
				tab.pressed.connect(func():action.emit(spec.command,spec.payload))
		elif row.has("heading"):
			label(row.heading,20,modal_rows,GOLD)
		elif row.has("text"):
			var t=label(row.text,17,modal_rows,SOFT)
			t.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
		else:
			var b:Button
			if kind=="base":
				if action_grid==null:
					action_grid=GridContainer.new()
					action_grid.name="BaseActionGrid"
					action_grid.columns=2
					action_grid.size_flags_horizontal=Control.SIZE_EXPAND_FILL
					action_grid.add_theme_constant_override("h_separation",12)
					action_grid.add_theme_constant_override("v_separation",10)
					modal_rows.add_child(action_grid)
				b=_base_action_card(row,action_grid)
			elif kind=="confirm":
				if confirm_actions==null:
					confirm_actions=HBoxContainer.new()
					confirm_actions.name="ConfirmationActions"
					confirm_actions.add_theme_constant_override("separation",12)
					modal_rows.add_child(confirm_actions)
				b=button(row.get("label",""),confirm_actions)
				b.size_flags_horizontal=Control.SIZE_EXPAND_FILL
				b.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
				b.disabled=row.get("disabled",false)
				if str(row.get("command","")) in ["title","pause","close","base"]:
					cancel_button=b
					FieldUI.style_action(b,true)
					confirm_actions.move_child(b,0)
			else:
				b=button(row.get("label",""),modal_rows)
				b.alignment=HORIZONTAL_ALIGNMENT_LEFT
				b.disabled=row.get("disabled",false)
			b.pressed.connect(func():action.emit(row.get("command",""),row.get("payload",null)))
	modal.show()
	_sync_notice()
	release_button.hide()
	_set_world_hud_visible(false)
	forecast_panel.hide()
	building_bar.hide()
	building_label.hide()
	crosshair.hide()
	prompt.hide()
	if cancel_button!=null:_focus_confirmation_cancel.call_deferred(cancel_button)

func _focus_confirmation_cancel(button:Button)->void:
	if modal.visible and modal_kind=="confirm" and is_instance_valid(button) and not button.disabled:
		button.grab_focus()

func _base_action_card(row:Dictionary,parent:Control)->Button:
	var card:=Button.new()
	card.text=str(row.get("label",""))
	card.clip_text=true
	card.custom_minimum_size=Vector2(0,96)
	card.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	card.disabled=bool(row.get("disabled",false))
	card.mouse_default_cursor_shape=Control.CURSOR_POINTING_HAND
	card.set_meta("command",row.get("command",""))
	card.set_meta("payload",row.get("payload",null))
	for state in ["font_color","font_hover_color","font_pressed_color","font_focus_color","font_disabled_color"]:
		card.add_theme_color_override(state,Color.TRANSPARENT)
	parent.add_child(card)
	var margin:=MarginContainer.new()
	margin.mouse_filter=Control.MOUSE_FILTER_IGNORE
	card.add_child(margin)
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for side in ["left","right"]:margin.add_theme_constant_override("margin_"+side,12)
	for side in ["top","bottom"]:margin.add_theme_constant_override("margin_"+side,10)
	var content:=HBoxContainer.new()
	content.mouse_filter=Control.MOUSE_FILTER_IGNORE
	content.add_theme_constant_override("separation",12)
	margin.add_child(content)
	var command:=str(row.get("command",""))
	var payload:=str(row.get("payload",""))
	var icon:Control
	if command=="rest":icon=FieldUI.ShelterGlyph.new()
	else:
		icon=ItemArt.new()
		icon.kind=_base_action_icon(command,payload)
	icon.mouse_filter=Control.MOUSE_FILTER_IGNORE
	icon.custom_minimum_size=Vector2(64,64)
	icon.size_flags_vertical=Control.SIZE_SHRINK_CENTER
	icon.modulate=Color(0.68,0.72,0.77,0.75) if card.disabled else Color.WHITE
	content.add_child(icon)
	var caption:=label(card.text,17,content,Color("#8c97a5") if card.disabled else INK)
	caption.name="ActionCaption"
	caption.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	caption.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	caption.size_flags_vertical=Control.SIZE_SHRINK_CENTER
	return card

func _base_action_icon(command:String,payload:String)->String:
	if command=="craft":return {"G1":"winch","G2":"hoist","workshop":"machine","G3":"mechanical","repair_kit":"kit"}.get(payload,"mechanical")
	if command.begins_with("facility_"):return "fuel" if payload=="fuel_rack" else "kit"
	return {"unload":"boards","refuel":"fuel","eat":"food","vehicle_repair":"kit","heater":"boards","build":"boards","repair_buildings_confirm":"kit","locate_building":"boards"}.get(command,"kit")

func close_panel() -> void:
	modal.hide()
	title_view.hide()
	_style_preview_for_title(false)
	inventory_dimmer.hide()
	_sync_notice()
	release_button.show()
	_set_world_hud_visible(not building_enabled)
	modal_kind=""
	building_bar.visible=building_enabled
	building_label.visible=building_enabled
	crosshair.visible=not building_enabled
	prompt.show()

func show_title(view_model:Dictionary)->void:
	show_panel("title",str(view_model.get("title","归途")),"",[])
	modal_column.hide()
	modal_grain.hide()
	modal.add_theme_stylebox_override("panel",StyleBoxEmpty.new())
	modal.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	title_view.show()
	title_view.configure(view_model)
	title_view.focus_default.call_deferred()
	_style_preview_for_title(true)
	_sync_notice()

func _style_preview_for_title(on_title:bool,over_modal:bool=false)->void:
	if not preview_status:return
	if on_title:
		preview_status.add_theme_font_size_override("font_size",14)
		preview_status.horizontal_alignment=HORIZONTAL_ALIGNMENT_RIGHT
		place(preview_status,Control.PRESET_TOP_RIGHT,Vector2(-490,26),Vector2(460,26))
		preview_status.z_index=2
	else:
		preview_status.add_theme_font_size_override("font_size",16)
		preview_status.horizontal_alignment=HORIZONTAL_ALIGNMENT_LEFT
		place(preview_status,Control.PRESET_TOP_LEFT,Vector2(32,6) if over_modal else Vector2(46,116),Vector2(520,26))
		preview_status.z_index=2

func show_inventory(view_model:Dictionary)->void:
	var was_inventory := modal.visible and modal_kind=="inventory"
	var previous_focus: String=inventory_view.focus_key() if was_inventory else ""
	show_panel("inventory",str(view_model.get("title","随车背包")),str(view_model.get("subtitle","物资随工程车运输；回基地卸货后用于建设。")),[])
	var dimensions := Vector2(minf(1040,root.size.x-32),minf(680,root.size.y-32))
	place(modal,Control.PRESET_CENTER,-dimensions*0.5,dimensions)
	var inventory_surface := FieldUI.panel_style()
	inventory_surface.shadow_color=Color(0,0,0,0.55)
	inventory_surface.shadow_size=24
	inventory_surface.shadow_offset=Vector2(0,8)
	modal.add_theme_stylebox_override("panel",inventory_surface)
	inventory_dimmer.show()
	if inventory_view.get_parent():inventory_view.get_parent().remove_child(inventory_view)
	modal_rows.add_child(inventory_view)
	inventory_view.show()
	inventory_view.configure(view_model)
	if not was_inventory:inventory_view.focus_selected.call_deferred()
	elif not previous_focus.is_empty():inventory_view._restore_focus.call_deferred(previous_focus)
	if not str(view_model.get("notice","")).is_empty():toast(str(view_model.notice))

func show_map(locations:Dictionary,player_pos:Vector3,vehicle_pos:Vector3,roads:Array=[],site_states:Dictionary={},selected_target:String="",winch_cleared:bool=false,trip_info:Dictionary={})->void:
	show_panel("map","区域地图",str(trip_info.get("forecast","选择地点后确认导航。地图显示实际道路；距离为直线距离。")),[])
	if map_view.get_parent():map_view.get_parent().remove_child(map_view)
	modal_rows.add_child(map_view)
	map_view.show()
	map_view.configure(locations,player_pos,vehicle_pos,roads,site_states,selected_target,winch_cleared,trip_info)

func show_forecast(conditions:Dictionary,shelter:String,enabled:bool)->void:
	forecast_panel.visible=enabled and _world_hud_enabled and not modal.visible
	var seconds=maxi(0,ceili(float(conditions.next_in)))
	forecast_label.text="%s  ·  %d:%02d 后%s%s"%[shelter,seconds/60,seconds%60,conditions.next_label," · 留意返程" if conditions.warning else ""]
	forecast_label.add_theme_color_override("font_color",FieldUI.WARNING if conditions.severe else GOLD if conditions.warning else SOFT)

func get_map_selected_target()->String:
	return map_view.selected_target

func get_map_target_status(target_key:String)->String:
	return map_view.target_status(target_key)

func toast(text:String)->void:
	message.text=text
	toast_time=4.5
	_sync_notice()

func clear_toast()->void:
	message.text=""
	toast_time=0.0
	_sync_notice()

func _sync_notice()->void:
	var active=toast_time>0.0 and not message.text.is_empty()
	message.visible=active and not modal.visible
	modal_notice.text=message.text if active else ""
	modal_notice.visible=active and modal.visible
	if is_instance_valid(title_view):title_view.set_notice(message.text if active and modal_kind=="title" else "")

func refresh(state:Dictionary,weight:float,capacity:float,dt:float)->void:
	for key in bars:
		var value:float=state.stats.get(key,100.0)
		bars[key].set_value(value,dt<=0.0)
	fuel_meter.value=state.fuel
	stat_labels.vehicle.text="燃料   %.1f / 80%s" % [state.fuel," · 偏低" if state.fuel<12 else ""]
	stat_labels.vehicle.modulate=FieldUI.WARNING if state.fuel<12 else Color.WHITE
	stat_labels.cargo.text="货舱   %.1f / %.0f kg" % [weight,capacity]
	if toast_time>0:
		toast_time-=dt
		if toast_time<=0:clear_toast()

func show_build(enabled:bool,kind:String="floor",rotation:int=0)->void:
	building_enabled=enabled
	if enabled:forecast_panel.hide()
	_set_world_hud_visible(not enabled and not modal.visible)
	building_bar.visible=enabled and not modal.visible
	building_label.visible=enabled and not modal.visible
	crosshair.visible=not enabled and not modal.visible
	if enabled:
		building_label.text="基地建造  /  %s  %d°    左键放置 · R旋转 · 滚轮缩放 · WASD移动视角" % [kind,rotation*90]

func set_progress(value:float,title:String)->void:
	progress.visible=value>=0
	progress_label.visible=value>=0
	progress.value=value*100
	progress_label.text=title+"  ·  Esc 取消"
