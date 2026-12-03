extends VBoxContainer
## Presentation only. The scene owns inventory truth and action availability.
signal action(command: String, payload: Variant)

const ItemArt = preload("res://scripts/item_art.gd")
const FieldUI = preload("res://scripts/field_ui.gd")
const TEXT := FieldUI.IVORY
const MUTED := FieldUI.MUTED
const COPPER := Color("#a7c0b0") # Legacy identifier; selection now uses muted sage.
const SURFACE := Color("#202731")
const PAPER_INK := FieldUI.IVORY
const PAPER_SECONDARY := FieldUI.MUTED
const CATEGORIES := {"all":"全部", "supplies":"补给", "materials":"材料", "equipment":"设备"}
const COMMANDS := ["eat", "repair", "portable_refuel", "base", "opening", "inventory_storage"]
var model: Dictionary = {}
var selected_id := ""
var category := "all"
var card_buttons: Dictionary = {}
var category_buttons: Dictionary = {}
var action_buttons: Array[Button] = []
var weight_label: Label
var load_bar: ProgressBar
var load_note: Label
var item_scroll: ScrollContainer
var grid: GridContainer
var empty_label: Label
var detail_scroll: ScrollContainer
var detail: VBoxContainer
var vehicle_bars: Dictionary = {}
var vehicle_labels: Dictionary = {}
var base_box: VBoxContainer
var item_action_box: VBoxContainer
var detail_title: Label
var description_label: Label
var usage_label: Label
var weight_detail: Label
var vehicle_title: Label
var reason_labels: Array[Label] = []
var visible_ids: Array[String] = []
var hero_art: Control
var cargo_list: VBoxContainer
var vehicle_strip: PanelContainer
var extra_action_row: HBoxContainer

class CardSurface extends Control:
	var selected := false
	func _ready()->void:mouse_filter=Control.MOUSE_FILTER_IGNORE
	func _draw()->void:
		draw_rect(Rect2(1,size.y-35,size.x-2,34),Color(0.035,0.045,0.06,0.55))
		if selected:
			draw_rect(Rect2(0,7,3,size.y-14),COPPER)
			draw_circle(Vector2(12,14),3,COPPER,true,-1,true)

class InspectionSurface extends Control:
	func _ready()->void:mouse_filter=Control.MOUSE_FILTER_IGNORE
	func _draw()->void:
		draw_line(Vector2(0,0),Vector2(0,size.y),Color(0.62,0.72,0.68,0.28),1)

func box(color:Color,border:int=0,edge:Color=COPPER)->StyleBoxFlat:
	var result := StyleBoxFlat.new()
	result.bg_color=color
	result.set_corner_radius_all(6)
	result.set_border_width_all(border)
	result.border_color=edge
	result.content_margin_left=10
	result.content_margin_right=10
	result.content_margin_top=8
	result.content_margin_bottom=8
	return result

func text_label(value:String,parent:Node,font_size:int=16,color:Color=TEXT)->Label:
	var label := Label.new()
	label.text=value
	label.add_theme_font_size_override("font_size",font_size)
	label.add_theme_color_override("font_color",color)
	label.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	label.mouse_filter=Control.MOUSE_FILTER_IGNORE
	parent.add_child(label)
	return label

func make_button(caption:String,parent:Node)->Button:
	var button := Button.new()
	button.text=caption
	button.custom_minimum_size.y=44
	button.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	button.add_theme_font_size_override("font_size",16)
	for state in ["normal","hover","pressed","focus","disabled"]:
		button.add_theme_stylebox_override(state,FieldUI.button_style(state,true))
	button.add_theme_color_override("font_color",TEXT)
	button.add_theme_color_override("font_hover_color",Color.WHITE)
	button.add_theme_color_override("font_pressed_color",TEXT)
	button.add_theme_color_override("font_disabled_color",Color("#8994a1"))
	button.focus_mode=Control.FOCUS_ALL
	button.mouse_default_cursor_shape=Control.CURSOR_POINTING_HAND
	parent.add_child(button)
	return button

func meter(parent:Node,height:float=7)->ProgressBar:
	var bar := ProgressBar.new()
	bar.custom_minimum_size.y=height
	bar.show_percentage=false
	bar.mouse_filter=Control.MOUSE_FILTER_IGNORE
	var track := box(Color("#10191d"))
	track.content_margin_top=0
	track.content_margin_bottom=0
	bar.add_theme_stylebox_override("background",track)
	var fill := box(COPPER)
	fill.content_margin_top=0
	fill.content_margin_bottom=0
	bar.add_theme_stylebox_override("fill",fill)
	parent.add_child(bar)
	return bar

func ensure_ui()->void:
	if weight_label:return
	custom_minimum_size=Vector2(0,520)
	size_flags_horizontal=Control.SIZE_EXPAND_FILL
	size_flags_vertical=Control.SIZE_EXPAND_FILL
	add_theme_constant_override("separation",8)
	mouse_filter=Control.MOUSE_FILTER_STOP
	var load_heading := HBoxContainer.new()
	add_child(load_heading)
	weight_label=text_label("",load_heading,21)
	weight_label.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	load_note=text_label("",load_heading,16,MUTED)
	load_note.custom_minimum_size.x=340
	load_note.horizontal_alignment=HORIZONTAL_ALIGNMENT_RIGHT
	load_bar=meter(self,4)
	var body := HBoxContainer.new()
	body.size_flags_vertical=Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation",20)
	add_child(body)
	cargo_list=VBoxContainer.new()
	cargo_list.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	cargo_list.size_flags_stretch_ratio=1.65
	cargo_list.add_theme_constant_override("separation",10)
	body.add_child(cargo_list)
	var filters := HBoxContainer.new()
	filters.add_theme_constant_override("separation",6)
	cargo_list.add_child(filters)
	for key in CATEGORIES:
		var button := make_button(CATEGORIES[key],filters)
		button.toggle_mode=true
		button.set_meta("inventory_focus","filter:"+key)
		button.pressed.connect(select_category.bind(key))
		category_buttons[key]=button
	item_scroll=ScrollContainer.new()
	item_scroll.horizontal_scroll_mode=ScrollContainer.SCROLL_MODE_DISABLED
	item_scroll.size_flags_vertical=Control.SIZE_EXPAND_FILL
	item_scroll.follow_focus=true
	cargo_list.add_child(item_scroll)
	var list := VBoxContainer.new()
	list.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	item_scroll.add_child(list)
	grid=GridContainer.new()
	grid.columns=4
	grid.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	grid.add_theme_constant_override("h_separation",8)
	grid.add_theme_constant_override("v_separation",8)
	list.add_child(grid)
	empty_label=text_label("这一分类暂无物资。\n探索后把资源装入工程车。",list,17,MUTED)
	empty_label.custom_minimum_size.y=120
	empty_label.vertical_alignment=VERTICAL_ALIGNMENT_CENTER
	empty_label.horizontal_alignment=HORIZONTAL_ALIGNMENT_CENTER
	var right_panel := PanelContainer.new()
	right_panel.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	right_panel.size_flags_stretch_ratio=1.0
	var well := box(Color("#202731"))
	well.content_margin_left=16
	well.content_margin_right=16
	well.content_margin_top=14
	well.content_margin_bottom=12
	well.shadow_color=Color(0,0,0,0.18)
	well.shadow_size=5
	right_panel.add_theme_stylebox_override("panel",well)
	body.add_child(right_panel)
	var paper := InspectionSurface.new()
	paper.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	right_panel.add_child(paper)
	var right := VBoxContainer.new()
	right.add_theme_constant_override("separation",6)
	right_panel.add_child(right)
	detail_scroll=ScrollContainer.new()
	detail_scroll.horizontal_scroll_mode=ScrollContainer.SCROLL_MODE_DISABLED
	detail_scroll.size_flags_vertical=Control.SIZE_EXPAND_FILL
	detail_scroll.follow_focus=true
	right.add_child(detail_scroll)
	detail=VBoxContainer.new()
	detail.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	detail.add_theme_constant_override("separation",6)
	detail_scroll.add_child(detail)
	item_action_box=VBoxContainer.new()
	item_action_box.add_theme_constant_override("separation",4)
	right.add_child(item_action_box)
	vehicle_strip=PanelContainer.new()
	vehicle_strip.add_theme_stylebox_override("panel",FieldUI.panel_style(true))
	add_child(vehicle_strip)
	var bottom := HBoxContainer.new()
	bottom.add_theme_constant_override("separation",18)
	vehicle_strip.add_child(bottom)
	vehicle_title=text_label("工程车状况",bottom,16,MUTED)
	vehicle_title.custom_minimum_size.x=188
	vehicle_title.size_flags_vertical=Control.SIZE_SHRINK_CENTER
	var systems := HBoxContainer.new()
	systems.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	systems.size_flags_vertical=Control.SIZE_SHRINK_CENTER
	systems.add_theme_constant_override("separation",12)
	bottom.add_child(systems)
	for system in {"power":"动力","mobility":"行走","electrical":"电气"}:
		var column := VBoxContainer.new()
		column.custom_minimum_size.x=60
		column.size_flags_horizontal=Control.SIZE_EXPAND_FILL
		systems.add_child(column)
		vehicle_labels[system]=text_label("",column,16,MUTED)
		vehicle_bars[system]=meter(column,4)
	base_box=VBoxContainer.new()
	base_box.custom_minimum_size.x=240
	base_box.add_theme_constant_override("separation",3)
	bottom.add_child(base_box)
	extra_action_row=HBoxContainer.new()
	extra_action_row.add_theme_constant_override("separation",16)
	add_child(extra_action_row)
	text_label("方向键选物资 · Enter / 空格使用 · Tab / Esc 关闭",self,16,MUTED)
	resized.connect(_fit_columns)

func _fit_columns()->void:
	if grid:grid.columns=4 if size.x>=880 else 3

func configure(view_model:Dictionary)->void:
	ensure_ui()
	var focus_owner := get_viewport().gui_get_focus_owner()
	var focus_key := str(focus_owner.get_meta("inventory_focus","")) if focus_owner and is_ancestor_of(focus_owner) else ""
	model=view_model.duplicate(true)
	var weight := finite_number(model.get("weight"),0)
	var capacity := maxf(0,finite_number(model.get("capacity"),0))
	weight_label.text="%s     %.1f / %.0f kg" % [str(model.get("storage_label","工程车货舱")),weight,capacity]
	load_bar.max_value=maxf(1,capacity)
	load_bar.value=weight
	load_bar.modulate=Color("#efa183") if weight>=capacity and capacity>0 else Color.WHITE
	var reserve := finite_number(model.get("reserved_weight"),0)
	load_note.text=("含随车补给 %.1f kg · " % reserve if reserve>0 else "")+("已超出载重上限" if weight>capacity else "已满载" if is_equal_approx(weight,capacity) and capacity>0 else "剩余载重 %.1f kg" % maxf(0,capacity-weight))
	vehicle_title.visible=bool(model.get("vehicle_owned",true))
	vehicle_bars.power.get_parent().get_parent().visible=bool(model.get("vehicle_owned",true))
	vehicle_title.text="工程车整备"+("\n油箱 %.1f / 80" % finite_number(model.fuel,0) if model.has("fuel") else "")
	for system in vehicle_bars:
		var value := clampf(finite_number(model.get("vehicle",{}).get(system),0),0,100)
		vehicle_bars[system].value=value
		vehicle_labels[system].text="%s %.0f" % [{"power":"动力","mobility":"行走","electrical":"电气"}[system],value]
	_clear(base_box)
	_clear(extra_action_row)
	extra_action_row.visible=model.has("extra_actions")
	vehicle_strip.visible=bool(model.get("vehicle_owned",true))
	for extra:Dictionary in model.get("extra_actions",[]):
		var column:=VBoxContainer.new()
		column.size_flags_horizontal=Control.SIZE_EXPAND_FILL
		extra_action_row.add_child(column)
		add_action(extra,column)
	_rebuild_cards()
	if model.get("base_action") is Dictionary:
		if model.has("extra_actions"):
			var column:=VBoxContainer.new()
			column.size_flags_horizontal=Control.SIZE_EXPAND_FILL
			extra_action_row.add_child(column)
			add_action(model.base_action,column)
		else:add_action(model.base_action,base_box)
	_restore_focus.call_deferred(focus_key)

func finite_number(value:Variant,fallback:float)->float:
	if (value is int or value is float) and is_finite(float(value)):return float(value)
	return fallback

func _clear(parent:Node)->void:
	for child in parent.get_children():
		parent.remove_child(child)
		child.queue_free()

func select_category(key:String)->void:
	if not CATEGORIES.has(key):return
	category=key
	_rebuild_cards()

func _rebuild_cards()->void:
	_clear(grid)
	card_buttons.clear()
	visible_ids.clear()
	for key in category_buttons:category_buttons[key].set_pressed_no_signal(key==category)
	for key in category_buttons:
		var count:=0
		for entry in model.get("items",[]):
			if entry is Dictionary and (key=="all" or entry.get("category","")==key):count+=1
		category_buttons[key].text="%s  %d"%[CATEGORIES[key],count]
		category_buttons[key].add_theme_stylebox_override("pressed",box(Color("#3b4a48"),1,COPPER))
	for item in model.get("items",[]):
		if not item is Dictionary or str(item.get("id","")).is_empty():continue
		if category!="all" and item.get("category","")!=category:continue
		var id := str(item.id)
		if card_buttons.has(id):continue
		visible_ids.append(id)
		var card := make_button("",grid)
		card.custom_minimum_size=Vector2(0,122)
		card.clip_contents=true
		card.toggle_mode=true
		card.set_meta("inventory_focus","item:"+id)
		card.add_theme_stylebox_override("normal",box(Color("#252d37"),1,Color("#35414d")))
		card.add_theme_stylebox_override("hover",box(Color("#323e49"),1,Color("#70848a")))
		card.add_theme_stylebox_override("pressed",box(Color("#34433f"),1,Color("#8fa99a")))
		var surface := CardSurface.new()
		surface.name="Surface"
		surface.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		card.add_child(surface)
		var icon := ItemArt.new()
		icon.name="ItemArt"
		icon.kind=str(item.get("icon","crate"))
		icon.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		icon.offset_left=8
		icon.offset_right=-8
		icon.offset_top=4
		icon.offset_bottom=-30
		card.add_child(icon)
		var name_label := text_label(str(item.get("label",id)),card,17)
		name_label.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
		name_label.offset_left=8
		name_label.offset_right=-8
		name_label.offset_top=-28
		name_label.offset_bottom=-3
		name_label.horizontal_alignment=HORIZONTAL_ALIGNMENT_CENTER
		name_label.max_lines_visible=1
		name_label.text_overrun_behavior=TextServer.OVERRUN_TRIM_ELLIPSIS
		var quantity := text_label("× %s" % quantity_text(item.get("quantity",0)),card,20,TEXT)
		quantity.name="Quantity"
		quantity.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
		quantity.offset_left=7
		quantity.offset_right=-9
		quantity.offset_top=6
		quantity.offset_bottom=28
		quantity.horizontal_alignment=HORIZONTAL_ALIGNMENT_RIGHT
		quantity.add_theme_color_override("font_shadow_color",Color.BLACK)
		quantity.add_theme_constant_override("shadow_offset_x",1)
		quantity.add_theme_constant_override("shadow_offset_y",1)
		if finite_number(item.get("quantity"),0)<=0:icon.modulate=Color(0.58,0.6,0.59,0.72)
		card.pressed.connect(select_item.bind(id))
		card.gui_input.connect(_card_input.bind(id))
		card_buttons[id]=card
	if not visible_ids.has(selected_id):selected_id=visible_ids[0] if not visible_ids.is_empty() else ""
	empty_label.visible=visible_ids.is_empty()
	select_item(selected_id)

func select_item(id:String)->void:
	if not id.is_empty() and not card_buttons.has(id):return
	var changed := selected_id!=id
	selected_id=id
	for key in card_buttons:
		card_buttons[key].set_pressed_no_signal(key==selected_id)
		var surface=card_buttons[key].get_node("Surface")
		surface.selected=key==selected_id
		surface.queue_redraw()
	_render_detail()
	if changed:detail_scroll.scroll_vertical=0

func _card_input(event:InputEvent,id:String)->void:
	if not event is InputEventKey or not event.pressed:return
	var code: int=event.keycode if event.keycode!=0 else event.physical_keycode
	if code in [KEY_ENTER,KEY_KP_ENTER,KEY_SPACE]:
		if not event.echo:
			select_item(id)
			for item in model.get("items",[]):
				if item is Dictionary and str(item.get("id",""))==id:
					for spec in item.get("actions",[]):
						if bool(spec.get("enabled",false)) and str(spec.get("command","")) in COMMANDS:
							action.emit(str(spec.command),spec.get("payload",null))
							break
		accept_event()
		return
	var step := 0
	if code==KEY_RIGHT:step=1
	elif code==KEY_LEFT:step=-1
	elif code==KEY_DOWN:step=grid.columns
	elif code==KEY_UP:step=-grid.columns
	else:return
	var index := clampi(visible_ids.find(id)+step,0,visible_ids.size()-1)
	select_item(visible_ids[index])
	card_buttons[selected_id].grab_focus()
	item_scroll.ensure_control_visible(card_buttons[selected_id])
	accept_event()

func _render_detail()->void:
	_clear(detail)
	_clear(item_action_box)
	action_buttons.clear()
	reason_labels.clear()
	var item: Dictionary={}
	for candidate in model.get("items",[]):
		if candidate is Dictionary and str(candidate.get("id",""))==selected_id:item=candidate;break
	if item.is_empty():
		detail_title=text_label("货舱待装载",detail,24,PAPER_INK)
		text_label("选择左侧物资查看用途。\n回收的材料与设备要回基地卸货后才能用于建设。",detail,16,PAPER_SECONDARY)
		return
	text_label("%s  /  持有 %s"%[CATEGORIES.get(item.get("category",""),"物资"),quantity_text(item.get("quantity",0))],detail,16,COPPER)
	detail_title=text_label(str(item.get("label",selected_id)),detail,25,PAPER_INK)
	detail_title.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	description_label=text_label(str(item.get("description","")),detail,17,PAPER_INK)
	hero_art=ItemArt.new()
	hero_art.name="InspectionArt"
	hero_art.kind=str(item.get("icon","crate"))
	hero_art.inspection=true
	hero_art.custom_minimum_size=Vector2(0,120)
	detail.add_child(hero_art)
	var unit:Variant=item.get("unit_weight")
	var total:Variant=item.get("total_weight")
	var mass_text := "单件 %.2f kg  ·  共 %.2f kg" % [float(unit),float(total)] if (unit is float or unit is int) and (total is float or total is int) else str(item.get("weight_note","重量已计入货舱载重"))
	weight_detail=text_label(mass_text,detail,16,PAPER_SECONDARY)
	usage_label=text_label(str(item.get("use","")),detail,16,PAPER_SECONDARY)
	for spec in item.get("actions",[]):
		if spec is Dictionary:add_action(spec,item_action_box)
	if item.get("actions",[]).is_empty():text_label("随车运输 · 回基地卸货后使用" if model.get("storage_label","")!="随身背包" else "随身携带 · 按物品用途使用",item_action_box,16,PAPER_SECONDARY)

func add_action(spec:Dictionary,parent:Node)->void:
	var command := str(spec.get("command",""))
	if command not in COMMANDS:return
	var enabled := bool(spec.get("enabled",false))
	var button := make_button(str(spec.get("label","操作")),parent)
	button.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	button.disabled=not enabled
	if enabled and parent==item_action_box:FieldUI.style_action(button,true)
	button.mouse_default_cursor_shape=Control.CURSOR_POINTING_HAND if enabled else Control.CURSOR_ARROW
	button.set_meta("inventory_focus","action:"+command)
	button.pressed.connect(func():
		if not button.disabled:action.emit(command,spec.get("payload",null)))
	action_buttons.append(button)
	if not enabled:
		var reason := str(spec.get("reason",""))
		if reason.is_empty():reason="当前条件不足，暂不可使用。"
		reason_labels.append(text_label(reason,parent,16,Color("#e5bca4")))

func _restore_focus(key:String)->void:
	if not is_visible_in_tree():return
	if key.is_empty():return
	for control in find_children("*","Button",true,false):
		if control.get_meta("inventory_focus","")==key and not control.disabled:
			control.grab_focus()
			return
	if card_buttons.has(selected_id):card_buttons[selected_id].grab_focus()

func focus_key()->String:
	var owner := get_viewport().gui_get_focus_owner()
	return str(owner.get_meta("inventory_focus","")) if owner and is_ancestor_of(owner) else ""

func focus_selected()->void:
	if is_visible_in_tree() and card_buttons.has(selected_id):card_buttons[selected_id].grab_focus()

func quantity_text(value:Variant)->String:
	var amount := finite_number(value,0)
	if is_equal_approx(amount,roundf(amount)):return str(int(roundf(amount)))
	return ("%.2f" % amount).trim_suffix("0").trim_suffix("0").trim_suffix(".")
