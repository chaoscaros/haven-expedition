extends VBoxContainer
## Presentation of authoritative service rows. Never infer prices or availability.
signal action(command:String,payload:Variant)
const UI=preload("res://scripts/field_ui.gd")
const ItemArt=preload("res://scripts/item_art.gd")
const SAGE:=Color("#a7c0b0")
var navigation:VBoxContainer
var service_scroll:ScrollContainer
var content:VBoxContainer
var cards:Array[Button]=[]
var navigation_buttons:Array[Button]=[]

class RestGlyph extends Control:
	func _draw()->void:
		var p:=size*.5
		draw_line(p+Vector2(-16,-12),p+Vector2(-16,12),Color("#a7c0b0"),2,true)
		draw_line(p+Vector2(16,0),p+Vector2(16,12),Color("#a7c0b0"),2,true)
		draw_rect(Rect2(p+Vector2(-14,-3),Vector2(28,9)),Color("#b6c2c7"))
		draw_rect(Rect2(p+Vector2(-12,-8),Vector2(8,4)),Color("#eeeae2"))
		draw_line(p+Vector2(-16,7),p+Vector2(16,7),Color("#a7c0b0"),2,true)

func _label(text:String,parent:Node,font_size:int=16,color:Color=UI.IVORY)->Label:
	var result:=Label.new()
	result.text=text
	result.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	result.add_theme_font_size_override("font_size",font_size)
	result.add_theme_color_override("font_color",color)
	result.mouse_filter=Control.MOUSE_FILTER_IGNORE
	parent.add_child(result)
	return result

func configure(stock:String,rows:Array)->void:
	name="BaseServiceView"
	custom_minimum_size.y=500
	size_flags_horizontal=Control.SIZE_EXPAND_FILL
	size_flags_vertical=Control.SIZE_EXPAND_FILL
	add_theme_constant_override("separation",18)
	var resources:=HBoxContainer.new()
	resources.name="BaseStock"
	resources.add_theme_constant_override("separation",8)
	add_child(resources)
	for value in stock.split("·",false):
		var chip:=PanelContainer.new()
		chip.size_flags_horizontal=Control.SIZE_EXPAND_FILL
		chip.add_theme_stylebox_override("panel",UI.panel_style(true))
		resources.add_child(chip)
		_label(value.strip_edges(),chip,16,SAGE)
	resources.visible=not stock.is_empty()
	var body:=HBoxContainer.new()
	body.add_theme_constant_override("separation",22)
	body.size_flags_vertical=Control.SIZE_EXPAND_FILL
	add_child(body)
	navigation=VBoxContainer.new()
	navigation.name="ServiceNavigation"
	navigation.custom_minimum_size.x=150
	navigation.add_theme_constant_override("separation",8)
	body.add_child(navigation)
	_label("养护站服务",navigation,14,UI.MUTED)
	service_scroll=ScrollContainer.new()
	service_scroll.name="ServiceScroll"
	service_scroll.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	service_scroll.size_flags_vertical=Control.SIZE_EXPAND_FILL
	service_scroll.horizontal_scroll_mode=ScrollContainer.SCROLL_MODE_DISABLED
	service_scroll.follow_focus=true
	body.add_child(service_scroll)
	content=VBoxContainer.new()
	content.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	content.add_theme_constant_override("separation",12)
	service_scroll.add_child(content)
	var grid:GridContainer
	for row in rows:
		if row.has("tabs"):
			for spec in row.tabs:
				var nav:=Button.new()
				nav.text=spec.label
				nav.custom_minimum_size.y=50
				nav.toggle_mode=true
				nav.button_pressed=spec.payload==row.get("selected","")
				nav.alignment=HORIZONTAL_ALIGNMENT_LEFT
				nav.add_theme_font_size_override("font_size",16)
				UI.style_action(nav)
				var selected:=UI.button_style("pressed")
				selected.bg_color=Color("#34433f")
				selected.border_width_left=3
				selected.border_color=SAGE
				nav.add_theme_stylebox_override("pressed",selected)
				nav.set_meta("base_focus",_key(str(spec.command),spec.get("payload",null)))
				navigation.add_child(nav)
				navigation_buttons.append(nav)
				nav.pressed.connect(func():action.emit(str(spec.command),spec.get("payload",null)))
		elif row.has("heading"):
			grid=null
			_label(str(row.heading),content,19)
		elif row.has("text"):
			grid=null
			_label(str(row.text),content,16,UI.MUTED)
		else:
			if grid==null:
				grid=GridContainer.new()
				grid.name="BaseActionGrid"
				grid.columns=2
				grid.add_theme_constant_override("h_separation",12)
				grid.add_theme_constant_override("v_separation",12)
				grid.size_flags_horizontal=Control.SIZE_EXPAND_FILL
				content.add_child(grid)
			cards.append(_card(row,grid))
	navigation.visible=not navigation_buttons.is_empty()
	if not navigation_buttons.is_empty():
		var spacer:=Control.new()
		spacer.size_flags_vertical=Control.SIZE_EXPAND_FILL
		navigation.add_child(spacer)
		_label("物资留在基地\n整备后再出发",navigation,14,UI.MUTED)

func _card(row:Dictionary,parent:Node)->Button:
	var card:=Button.new()
	card.text=str(row.get("label",""))
	card.clip_text=true
	card.custom_minimum_size=Vector2(0,96)
	card.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	card.disabled=bool(row.get("disabled",false))
	card.mouse_default_cursor_shape=Control.CURSOR_POINTING_HAND if not card.disabled else Control.CURSOR_ARROW
	card.set_meta("command",row.get("command",""))
	card.set_meta("payload",row.get("payload",null))
	card.set_meta("base_focus",_key(str(row.get("command","")),row.get("payload",null)))
	UI.style_action(card)
	# These cards touch a scrolling viewport edge. Keep their complete focus
	# stroke inside the card instead of clipping the shared outward halo.
	var card_focus:=UI.button_style("focus")
	card_focus.expand_margin_left=0;card_focus.expand_margin_right=0
	card_focus.expand_margin_top=0;card_focus.expand_margin_bottom=0
	card.add_theme_stylebox_override("focus",card_focus)
	for state in ["font_color","font_hover_color","font_pressed_color","font_focus_color","font_disabled_color"]:
		card.add_theme_color_override(state,Color.TRANSPARENT)
	parent.add_child(card)
	var margin:=MarginContainer.new()
	margin.mouse_filter=Control.MOUSE_FILTER_IGNORE
	card.add_child(margin)
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for side in ["left","right","top","bottom"]:margin.add_theme_constant_override("margin_"+side,12)
	var content_row:=HBoxContainer.new()
	content_row.mouse_filter=Control.MOUSE_FILTER_IGNORE
	content_row.add_theme_constant_override("separation",12)
	margin.add_child(content_row)
	var command:=str(row.get("command",""))
	var payload:=str(row.get("payload",""))
	var icon:Control
	if command=="rest":icon=RestGlyph.new()
	else:
		icon=ItemArt.new()
		icon.kind=_icon(command,payload)
	icon.custom_minimum_size=Vector2(50,56)
	icon.size_flags_vertical=Control.SIZE_SHRINK_CENTER
	icon.mouse_filter=Control.MOUSE_FILTER_IGNORE
	icon.modulate=Color(.72,.76,.79,.65) if card.disabled else Color.WHITE
	content_row.add_child(icon)
	var copy:=VBoxContainer.new()
	copy.mouse_filter=Control.MOUSE_FILTER_IGNORE
	copy.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	copy.size_flags_vertical=Control.SIZE_SHRINK_CENTER
	copy.add_theme_constant_override("separation",6)
	content_row.add_child(copy)
	var parts:=card.text.split("/",true,1)
	var title:=parts[0].strip_edges()
	var note:=parts[1].strip_edges() if parts.size()>1 else ""
	var bracket:=title.find("（")
	if bracket>0 and note.is_empty():
		note=title.substr(bracket+1).trim_suffix("）")
		title=title.substr(0,bracket).strip_edges()
	var caption:=_label(title,copy,18,UI.MUTED if card.disabled else UI.IVORY)
	caption.name="ActionCaption"
	if not note.is_empty():
		var detail:=_label(note,copy,16,UI.MUTED)
		detail.name="ActionConditions"
	if row.has("reason") and not str(row.reason).is_empty():
		var reason:=_label(str(row.reason),copy,16,Color("#e5bca4"))
		reason.name="DisabledReason"
	margin.minimum_size_changed.connect(func():card.custom_minimum_size.y=maxf(96,margin.get_combined_minimum_size().y))
	card.pressed.connect(func():action.emit(command,row.get("payload",null)))
	return card

func _icon(command:String,payload:String)->String:
	if command=="craft":return {"G1":"winch","G2":"hoist","workshop":"machine","G3":"mechanical","repair_kit":"kit"}.get(payload,"mechanical")
	if command.begins_with("facility_"):return "fuel" if payload=="fuel_rack" else "kit"
	return {"unload":"boards","refuel":"fuel","eat":"food","vehicle_repair":"kit","heater":"boards","build":"boards","repair_buildings_confirm":"kit","locate_building":"boards"}.get(command,"kit")

func _key(command:String,payload:Variant)->String:
	return command+":"+JSON.stringify(payload)

func restore_focus(key:String)->void:
	# Wait for the modal, stock row and wrapped card heights to finish layout;
	# follow_focus alone can scroll against the previous zero-height viewport.
	if not is_inside_tree():return
	await get_tree().process_frame
	if not is_inside_tree() or not is_visible_in_tree():return
	for control in find_children("*","Button",true,false):
		if control.get_meta("base_focus","")==key and not control.disabled:
			control.grab_focus()
			if service_scroll.is_ancestor_of(control):service_scroll.ensure_control_visible(control)
			return
	for card in cards:
		if not card.disabled:
			card.grab_focus()
			service_scroll.ensure_control_visible(card)
			return
