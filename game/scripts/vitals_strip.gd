extends Control
## Survival presentation only. Main owns I/J and pause; values are not simulation state.
signal detail_visibility_changed
const HudActionButton := preload("res://scripts/hud_action_button.gd")
const KEYS := ["health","warmth","food","water","energy"]
const TITLES := {"health":"生命","warmth":"体温","food":"食物","water":"饮水","energy":"体力"}
const WARNINGS := {"health":"虚弱","warmth":"低温","food":"饥饿","water":"缺水","energy":"疲惫"}
const INK := Color("#eeeae2")
const MUTED := Color("#c6cfcd")
const SAGE := Color("#a9c7b5")
const LOW := Color("#edc58d")
const CRITICAL := Color("#f4a18b")
const DARK := Color("#101a1e")
var values := {"health":100.0,"warmth":100.0,"food":100.0,"water":100.0,"energy":100.0}
var display_values := values.duplicate()
var details_open := false
var details_button: Button
var details_panel: PanelContainer
var exact_labels: Dictionary = {}
var _hovered := false
var _focused := false
var _font: Font
var _weight: Font
var _scrim: ImageTexture

func setup(font: Font = null) -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	custom_minimum_size = Vector2(376,152)
	size = custom_minimum_size
	_font = font if font else ThemeDB.fallback_font
	_weight = _font
	if _font is SystemFont:
		_weight = _font.duplicate()
		_weight.font_weight = 600
	var texture := Image.create(64,32,false,Image.FORMAT_RGBA8)
	for y in 32:
		for x in 64:
			var u := float(x)/63.0
			var v := float(y)/31.0
			var side := smoothstep(0.0,0.08,u)*(1.0-smoothstep(0.62,1.0,u))
			var vertical := smoothstep(0.0,0.18,v)*(1.0-smoothstep(0.73,1.0,v))
			texture.set_pixel(x,y,Color(0.035,0.055,0.063,0.42*side*vertical))
	_scrim = ImageTexture.create_from_image(texture)
	details_button = HudActionButton.new()
	details_button.set("shortcut_hint","I")
	details_button.name = "ExactSurvivalValues"
	details_button.text = "I  状态详情"
	details_button.position = Vector2(101,112)
	details_button.size = Vector2(176,40)
	details_button.custom_minimum_size = Vector2(176,40)
	details_button.add_theme_font_override("font",_font)
	details_button.add_theme_font_size_override("font_size",18)
	details_button.tooltip_text = "查看五项精确读数；键盘 I 可固定展开"
	add_child(details_button)
	details_button.pressed.connect(toggle_details)
	details_button.mouse_entered.connect(func():_hovered=true;_sync_details())
	details_button.mouse_exited.connect(func():_hovered=false;_sync_details())
	details_button.focus_entered.connect(func():_focused=true;_sync_details())
	details_button.focus_exited.connect(func():_focused=false;_sync_details())
	details_panel = PanelContainer.new()
	details_panel.name = "ExactValuesPanel"
	# Fit the five real rows; reserve space for the warning line above the ring.
	details_panel.position = Vector2(0,-216)
	details_panel.size = Vector2(376,178)
	details_panel.resized.connect(func():details_panel.position.y=-details_panel.size.y-38)
	details_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var plate := StyleBoxFlat.new()
	plate.bg_color = Color(0.035,0.055,0.063,0.96)
	plate.set_corner_radius_all(3)
	plate.border_color = Color(0.65,0.74,0.72,0.32)
	plate.border_width_top = 1
	plate.set_content_margin_all(14)
	details_panel.add_theme_stylebox_override("panel",plate)
	add_child(details_panel)
	var rows := VBoxContainer.new()
	rows.add_theme_constant_override("separation",5)
	rows.mouse_filter = Control.MOUSE_FILTER_IGNORE
	details_panel.add_child(rows)
	for key in KEYS:
		var row := Label.new()
		row.name = key.capitalize()+"Exact"
		row.add_theme_font_override("font",_font)
		row.add_theme_font_size_override("font_size",18)
		row.add_theme_color_override("font_color",INK)
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		rows.add_child(row)
		exact_labels[key] = row
	details_panel.position.y=-details_panel.size.y-38
	_sync_details()
	_update_labels()

func set_value(key: String, value: float, snap: bool = false) -> void:
	if not values.has(key) or not is_finite(value): return
	var next_value:=clampf(value,0,100)
	if is_equal_approx(float(values[key]),next_value) and (not snap or is_equal_approx(float(display_values[key]),next_value)):return
	values[key] = next_value
	if snap: display_values[key] = values[key]
	_update_labels()
	queue_redraw()

func advance(delta: float, paused: bool = false) -> void:
	if paused or not is_finite(delta) or delta<=0: return
	var changed := false
	for key in KEYS:
		if absf(float(values[key])-float(display_values[key]))>0.01:
			display_values[key] = lerpf(display_values[key],values[key],1.0-exp(-10.0*minf(delta,0.25)))
			changed = true
	if changed: queue_redraw()

func toggle_details() -> void:
	if details_open:
		collapse_details()
	else:
		details_open=true
		_sync_details()

func collapse_details() -> void:
	details_open = false
	_hovered = false
	_focused = false
	if details_button.has_focus(): details_button.release_focus()
	_sync_details()

func _sync_details() -> void:
	if not details_panel: return
	details_panel.visible = details_open or _hovered or _focused
	details_button.text = "I  收起读数" if details_open else "I  状态详情"
	detail_visibility_changed.emit()

func _update_labels() -> void:
	for key in exact_labels:
		var warning := " · "+str(WARNINGS[key]) if float(values[key])<25 else ""
		exact_labels[key].text = "%s     %.1f / 100%s"%[TITLES[key],values[key],warning]
		exact_labels[key].add_theme_color_override("font_color",_accent(key))

func _accent(key: String) -> Color:
	return CRITICAL if float(values[key])<10 else LOW if float(values[key])<25 else SAGE if key=="health" else INK

func get_readout() -> Dictionary:
	var warnings: Array[String] = []
	for key in KEYS:
		if float(values[key])<25: warnings.append(WARNINGS[key])
	return {"values":values.duplicate(),"display_values":display_values.duplicate(),"warnings":warnings,
		"details_visible":details_panel.visible,"details_open":details_open,"primary":"health","secondary_style":"thin_bars",
		"exact_texts":exact_labels.values().map(func(node):return node.text)}

func _draw() -> void:
	if _font == null: return
	draw_texture_rect(_scrim,Rect2(-24,-28,445,190),false)
	var center := Vector2(44,56)
	draw_circle(center,34,Color(0.03,0.055,0.06,0.25),true,-1,true)
	draw_arc(center,36,PI*0.65,PI*2.35,64,Color(0.015,0.025,0.035,0.85),5,true)
	draw_arc(center,36,PI*0.65,PI*2.35,64,Color(0.7,0.78,0.78,0.32),2,true)
	draw_arc(center,36,PI*0.65,PI*0.65+PI*1.7*float(display_values.health)/100.0,64,_accent("health"),3,true)
	text_at("生命",Vector2(26,112),18,MUTED)
	var number := str(roundi(values.health))
	var width := _weight.get_string_size(number,HORIZONTAL_ALIGNMENT_LEFT,-1,30).x
	text_at(number,Vector2(44-width/2,66),30,INK,true)
	for i in range(1,KEYS.size()):
		var key: String = KEYS[i]
		var y := 17.0+(i-1)*26.5
		var accent := _accent(key)
		draw_icon(key,Vector2(103,y),accent)
		text_at(TITLES[key],Vector2(118,y+6),18,MUTED)
		var bar := Rect2(165,y-1,128,3)
		draw_rect(bar.grow(1),Color(0.015,0.025,0.035,0.82))
		draw_rect(bar,Color(0.70,0.78,0.78,0.32))
		bar.size.x *= float(display_values[key])/100.0
		draw_rect(bar,accent)
		if float(values[key])<25:
			text_at(WARNINGS[key],Vector2(306,y+6),18,accent)
	var alerts: Array[String] = get_readout().warnings
	if not alerts.is_empty():
		text_at("!  "+" · ".join(alerts),Vector2(0,-6),18,CRITICAL if float(values.health)<10 else LOW)

func text_at(text: String, pos: Vector2, font_size: int, color: Color, weighted: bool = false) -> void:
	var font := _weight if weighted else _font
	draw_string_outline(font,pos,text,HORIZONTAL_ALIGNMENT_LEFT,-1,font_size,2,Color(0.01,0.02,0.03,0.96))
	draw_string(font,pos,text,HORIZONTAL_ALIGNMENT_LEFT,-1,font_size,color)

func draw_icon(key: String, at: Vector2, color: Color) -> void:
	draw_set_transform(at)
	# One line weight for every instrument. Dark under-strokes keep the thin
	# shapes legible over snow without surrounding them with opaque tiles.
	var points := PackedVector2Array()
	match key:
		"warmth":
			points=PackedVector2Array([Vector2(-2,-7),Vector2(2,-7),Vector2(2,1),Vector2(4,3),Vector2(4,6),Vector2(2,8),Vector2(-2,8),Vector2(-4,6),Vector2(-4,3),Vector2(-2,1),Vector2(-2,-7)])
		"food":
			points=PackedVector2Array([Vector2(-5,-6),Vector2(5,-6),Vector2(5,7),Vector2(-5,7),Vector2(-5,-6),Vector2(-5,-3),Vector2(5,-3)])
		"water":
			points=PackedVector2Array([Vector2(0,-8),Vector2(5,0),Vector2(5,4),Vector2(2,7),Vector2(-2,7),Vector2(-5,4),Vector2(-5,0),Vector2(0,-8)])
		"energy":
			points=PackedVector2Array([Vector2(2,-8),Vector2(-5,1),Vector2(0,1),Vector2(-2,8),Vector2(6,-2),Vector2(1,-2),Vector2(2,-8)])
	if not points.is_empty():
		draw_polyline(points,Color(0.015,0.025,0.035,0.96),3.5,true)
		draw_polyline(points,color,1.5,true)
	draw_set_transform(Vector2.ZERO)
