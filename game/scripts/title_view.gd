extends Control
## Native title composition. The right side deliberately contains no fake artwork:
## the actual game camera provides the home and vehicle behind this transparent UI.
signal action(command: String, payload: Variant)

const FieldUI := preload("res://scripts/field_ui.gd")
const INK := FieldUI.IVORY
const SOFT := FieldUI.MUTED
const NOTICE := FieldUI.ACCENT
var model: Dictionary = {}
var buttons: Dictionary = {}
var button_map: Dictionary = {}
var title_label: Label
var subtitle_label: Label
var continue_reason: Label
var notice_label: Label
var footer_label: Label
var version_label: Label
var menu: VBoxContainer
var identity: VBoxContainer
var rule: HSeparator
var secondary_rule: HSeparator
var side_shade: GradientTexture2D
var edge_shade: GradientTexture2D
var _action_font: SystemFont

func _ready()->void:
	mouse_filter=Control.MOUSE_FILTER_STOP
	texture_filter=CanvasItem.TEXTURE_FILTER_LINEAR
	ensure_ui()
	resized.connect(_layout)
	_layout()

func _draw()->void:
	# Each continuous texture is drawn once. Adjacent translucent strips would
	# overlap at their edges and create dark double-blended vertical seams.
	if side_shade:draw_texture_rect(side_shade,Rect2(Vector2.ZERO,size),false)
	if edge_shade:draw_texture_rect(edge_shade,Rect2(Vector2.ZERO,size),false)

func _make_shade(offsets:PackedFloat32Array,colors:PackedColorArray,vertical:bool=false)->GradientTexture2D:
	var gradient := Gradient.new()
	gradient.offsets=offsets
	gradient.colors=colors
	var texture := GradientTexture2D.new()
	texture.gradient=gradient
	texture.width=1 if vertical else 2048
	texture.height=512 if vertical else 1
	texture.fill_from=Vector2.ZERO
	texture.fill_to=Vector2(0,1) if vertical else Vector2(1,0)
	return texture

func label(value:String,parent:Node,font_size:int,color:Color=INK)->Label:
	var node := Label.new()
	node.text=value
	node.add_theme_font_size_override("font_size",font_size)
	node.add_theme_color_override("font_color",color)
	node.mouse_filter=Control.MOUSE_FILTER_IGNORE
	node.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(node)
	return node

func button_style(color:Color,edge:Color=Color.TRANSPARENT,left:int=0)->StyleBoxFlat:
	var surface := StyleBoxFlat.new()
	surface.bg_color=color
	surface.border_color=edge
	surface.border_width_left=left
	surface.set_corner_radius_all(5)
	surface.content_margin_left=18
	surface.content_margin_right=12
	surface.content_margin_top=9
	surface.content_margin_bottom=9
	return surface

func _apply_button_appearance(button:Button,primary:bool)->void:
	FieldUI.style_action(button,primary)
	button.custom_minimum_size.y=54 if primary else 44
	button.add_theme_font_size_override("font_size",22 if primary else 18)
	if not primary:
		button.get_theme_stylebox("normal").bg_color=Color.TRANSPARENT
		button.add_theme_color_override("font_color",SOFT)
	for state in ["normal","hover","pressed","focus","disabled"]:
		var style := button.get_theme_stylebox(state) as StyleBoxFlat
		style.content_margin_left=20
		style.content_margin_right=16
		style.content_margin_top=9
		style.content_margin_bottom=9
	# This is a focus-only outline, not a permanent decorative menu border.
	button.get_theme_stylebox("focus").border_width_left=3
	if primary:
		if not _action_font:
			_action_font=SystemFont.new()
			_action_font.font_names=PackedStringArray(["Microsoft YaHei UI","Microsoft YaHei","Noto Sans CJK SC"])
			_action_font.font_weight=600
		button.add_theme_font_override("font",_action_font)
	else:
		button.remove_theme_font_override("font")

func make_button(id:String,caption:String,primary:bool)->Button:
	var button := Button.new()
	button.name="Title_"+id
	button.text=caption
	button.alignment=HORIZONTAL_ALIGNMENT_LEFT
	button.custom_minimum_size.y=54 if primary else 44
	button.focus_mode=Control.FOCUS_ALL
	button.mouse_default_cursor_shape=Control.CURSOR_POINTING_HAND
	_apply_button_appearance(button,primary)
	button.pressed.connect(_activate.bind(id))
	button.gui_input.connect(_navigate.bind(id))
	menu.add_child(button)
	buttons[id]=button
	return button

func divider(parent:Node)->HSeparator:
	var separator := HSeparator.new()
	var line := StyleBoxLine.new()
	line.color=Color(0.67,0.73,0.83,0.20)
	line.thickness=1
	separator.add_theme_stylebox_override("separator",line)
	separator.custom_minimum_size.y=12
	parent.add_child(separator)
	return separator

func ensure_ui()->void:
	if title_label:return
	side_shade=_make_shade(PackedFloat32Array([0,0.32,0.68,1]),PackedColorArray([
		Color(0.022,0.029,0.041,0.95),Color(0.022,0.029,0.041,0.95),
		Color(0.022,0.029,0.041,0),Color(0.022,0.029,0.041,0)]))
	edge_shade=_make_shade(PackedFloat32Array([0,0.10,0.90,1]),PackedColorArray([
		Color(0.012,0.018,0.022,0.24),Color(0.012,0.018,0.022,0),
		Color(0.012,0.018,0.022,0),Color(0.012,0.018,0.022,0.25)]),true)
	identity=VBoxContainer.new()
	identity.add_theme_constant_override("separation",6)
	identity.mouse_filter=Control.MOUSE_FILTER_IGNORE
	add_child(identity)
	title_label=label("归途",identity,80)
	var display_font := SystemFont.new()
	display_font.font_names=PackedStringArray(["Microsoft YaHei UI","Microsoft YaHei","Noto Sans CJK SC"])
	display_font.font_weight=700
	title_label.add_theme_font_override("font",display_font)
	subtitle_label=label("生存与远征",identity,19,SOFT)
	rule=divider(identity)
	menu=VBoxContainer.new()
	menu.add_theme_constant_override("separation",9)
	menu.mouse_filter=Control.MOUSE_FILTER_IGNORE
	add_child(menu)
	make_button("new","开始新的旅程",true)
	make_button("continue","继续旅程",true)
	continue_reason=label("",menu,14,SOFT)
	secondary_rule=divider(menu)
	make_button("settings","画面与操作",false)
	make_button("help","操作指南",false)
	make_button("quit","退出游戏",false)
	button_map=buttons
	notice_label=label("",self,15,NOTICE)
	notice_label.hide()
	footer_label=label("",self,14,SOFT)
	version_label=label("",self,13,SOFT)
	version_label.horizontal_alignment=HORIZONTAL_ALIGNMENT_RIGHT

func configure(view_model:Dictionary)->void:
	ensure_ui()
	model=view_model.duplicate(true)
	title_label.text=str(model.get("title","归途"))
	subtitle_label.text=str(model.get("subtitle","生存与远征"))
	buttons["continue"].disabled=not bool(model.get("continue_enabled",false))
	var has_save:bool=not buttons["continue"].disabled
	menu.move_child(buttons["continue"] if has_save else buttons["new"],0)
	menu.move_child(buttons["new"] if has_save else buttons["continue"],1)
	buttons["new"].text="重新开始…" if has_save else "开始新的旅程"
	for id in ["new","continue"]:
		var primary:bool=(id=="continue") if has_save else (id=="new")
		_apply_button_appearance(buttons[id],primary)
	buttons["continue"].mouse_default_cursor_shape=Control.CURSOR_ARROW if buttons["continue"].disabled else Control.CURSOR_POINTING_HAND
	continue_reason.text=str(model.get("continue_reason","暂无可读取的旅程。")) if buttons["continue"].disabled else ""
	continue_reason.visible=not continue_reason.text.is_empty()
	footer_label.text=str(model.get("footer",""))
	version_label.text=str(model.get("version",""))
	set_notice("")
	_layout()

func _layout()->void:
	if not identity:return
	var left := maxf(46,size.x*0.065)
	var width := clampf(size.x*0.285,330,410)
	identity.position=Vector2(left,size.y*0.11)
	identity.size=Vector2(width,150)
	menu.position=Vector2(left,size.y*0.11+174)
	menu.size=Vector2(width,menu.get_combined_minimum_size().y)
	notice_label.position=Vector2(left,menu.position.y+menu.size.y+12)
	notice_label.size=Vector2(width+40,40)
	footer_label.position=Vector2(left,size.y-48)
	footer_label.size=Vector2(size.x*0.6,28)
	version_label.position=Vector2(size.x-230,size.y-45)
	version_label.size=Vector2(180,25)
	queue_redraw()

func set_notice(value:String)->void:
	if notice_label:
		notice_label.text=value
		notice_label.visible=not value.is_empty()

func focus_default()->void:
	if not is_visible_in_tree():return
	buttons["continue" if not buttons["continue"].disabled else "new"].grab_focus()

func _activate(id:String)->void:
	if not is_visible_in_tree() or not buttons.has(id) or buttons[id].disabled:return
	var command: String={"new":str(model.get("new_command","new")),"continue":"load","settings":"settings","help":"help","quit":"quit"}.get(id,"")
	if not command.is_empty():action.emit(command,null)

func _navigate(event:InputEvent,id:String)->void:
	if not event is InputEventKey or not event.pressed:return
	var key: int=event.keycode if event.keycode!=0 else event.physical_keycode
	if key not in [KEY_UP,KEY_DOWN,KEY_HOME,KEY_END]:return
	var enabled: Array[String]=[]
	var order:=["continue","new","settings","help","quit"] if not buttons["continue"].disabled else ["new","continue","settings","help","quit"]
	for candidate in order:
		if not buttons[candidate].disabled:enabled.append(candidate)
	var index := enabled.find(id)
	if key==KEY_HOME:index=0
	elif key==KEY_END:index=enabled.size()-1
	else:index=posmod(index+(1 if key==KEY_DOWN else -1),enabled.size())
	buttons[enabled[index]].grab_focus()
	accept_event()
