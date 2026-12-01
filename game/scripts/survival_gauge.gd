extends Control
## Field instrument: solid pictogram, immediate number and cosmetic segmented track.
const FieldUI=preload("res://scripts/field_ui.gd")

const CELL_SIZE := Vector2(92.0, 88.0)
const INK := FieldUI.IVORY
const MUTED := FieldUI.MUTED
const LOW := FieldUI.BRASS
const CRITICAL := FieldUI.WARNING
const SHADOW := Color(0.015,0.025,0.02,0.62)
const WARNINGS := {"health":"虚弱", "warmth":"低温", "food":"饥饿", "water":"缺水", "energy":"疲惫"}

var key := "health"
var title := "生命"
var value := 100.0
var display_value := 100.0
var _font: Font
var _number_font:Font
var _solid_styles:Dictionary={}

func _init() -> void:
	custom_minimum_size = CELL_SIZE
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	focus_mode = Control.FOCUS_NONE
	clip_contents = false
	size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	size_flags_vertical = Control.SIZE_SHRINK_BEGIN

func configure(stat_key: String, stat_title: String, font: Font) -> void:
	key = stat_key if WARNINGS.has(stat_key) else "health"
	title = stat_title
	_font = font if font != null else ThemeDB.fallback_font
	_number_font=_font
	if _font is SystemFont:
		var weighted:=_font.duplicate() as SystemFont
		weighted.font_weight=600
		_number_font=weighted
	queue_redraw()

func set_value(new_value: float, snap: bool = false) -> void:
	# Invalid simulation samples must never poison arc geometry or the number.
	if not is_finite(new_value):
		return
	var next_value := clampf(new_value, 0.0, 100.0)
	if value == next_value and (not snap or display_value == next_value):
		return
	value = next_value
	if snap:
		display_value = value
	queue_redraw()

func advance(delta: float, paused: bool = false) -> void:
	if paused or not is_finite(delta) or delta <= 0.0 or display_value == value:
		return
	display_value = lerpf(display_value, value, 1.0 - exp(-10.0 * minf(delta, 0.25)))
	if absf(display_value - value) < 0.025:
		display_value = value
	queue_redraw()

func get_readout() -> Dictionary:
	var warning := str(WARNINGS[key]) if value < 25.0 else ""
	return {
		"key":key, "title":title, "value":value, "display_value":display_value,
		"number_text":str(roundi(value)), "status_text":warning,
		"label_text":title if warning.is_empty() else title + "·" + warning,
		"number_font_size":26,"label_font_size":16,"indicator":"segmented"
	}

func _draw() -> void:
	if _font == null:
		_font = ThemeDB.fallback_font
	if _number_font==null:_number_font=_font
	var accent := CRITICAL if value < 10.0 else (LOW if value < 25.0 else INK)
	draw_set_transform(Vector2(19,25))
	_draw_solid_icon(accent)
	draw_set_transform(Vector2.ZERO)
	var readout := get_readout()
	var number_width:=_number_font.get_string_size(readout.number_text,HORIZONTAL_ALIGNMENT_LEFT,-1,26).x
	var origin:=Vector2(86-number_width,35)
	draw_string(_number_font,origin+Vector2.ONE,readout.number_text,HORIZONTAL_ALIGNMENT_LEFT,-1,26,SHADOW)
	draw_string(_number_font,origin,readout.number_text,HORIZONTAL_ALIGNMENT_LEFT,-1,26,CRITICAL if value<10 else INK)
	for i in range(10):
		var rect:=Rect2(Vector2(7+i*8,49),Vector2(6,4))
		draw_rect(rect,Color(0.68,0.70,0.61,0.21))
		var fill:=clampf(display_value/10.0-i,0.0,1.0)
		if fill>0.0:draw_rect(Rect2(rect.position,Vector2(rect.size.x*fill,4)),accent)
	_draw_text_centered(readout.label_text, 16, 62.0, 22.0, accent if value < 25.0 else MUTED)

func _draw_solid_icon(color:Color)->void:
	match key:
		"warmth":
			draw_style_box(_solid_style(color,3),Rect2(-4,-14,8,23))
			draw_circle(Vector2(0,8),7,color,true,-1.0,true)
			draw_line(Vector2(0,-10),Vector2(0,9),FieldUI.SLATE,2,true)
			for y in [-9,-3,3]:draw_line(Vector2(7,y),Vector2(11,y),color,2,true)
		"food":
			draw_style_box(_solid_style(color,2),Rect2(-11,-11,22,23))
			draw_rect(Rect2(-9,-14,18,3),color)
			draw_line(Vector2(-9,-7),Vector2(9,-7),FieldUI.SLATE,2,true)
			draw_colored_polygon(PackedVector2Array([Vector2(0,-3),Vector2(4,2),Vector2(0,8),Vector2(-4,2)]),FieldUI.SLATE)
		"water":
			draw_colored_polygon(PackedVector2Array([Vector2(0,-15),Vector2(9,-2),Vector2(11,4),Vector2(8,11),Vector2(0,14),Vector2(-8,11),Vector2(-11,4),Vector2(-9,-2)]),color)
			draw_polyline(PackedVector2Array([Vector2(-6,3),Vector2(-5,7),Vector2(-2,9)]),FieldUI.SLATE,2,true)
		"energy":
			draw_colored_polygon(PackedVector2Array([Vector2(3,-15),Vector2(-11,3),Vector2(-2,3),Vector2(-4,15),Vector2(12,-4),Vector2(3,-4)]),color)
		_:
			draw_colored_polygon(PackedVector2Array([Vector2(-12,-4),Vector2(-12,-9),Vector2(-8,-13),Vector2(-4,-13),Vector2(0,-8),Vector2(4,-13),Vector2(8,-13),Vector2(12,-9),Vector2(12,-4),Vector2(9,3),Vector2(0,12),Vector2(-9,3)]),color)
			draw_polyline(PackedVector2Array([Vector2(-10,0),Vector2(-5,0),Vector2(-2,-4),Vector2(1,4),Vector2(4,-1),Vector2(9,-1)]),FieldUI.SLATE,2,true)

func _solid_style(color:Color,radius:int)->StyleBoxFlat:
	var cache_key:=str(radius)+color.to_html()
	if _solid_styles.has(cache_key):return _solid_styles[cache_key]
	var result:=StyleBoxFlat.new()
	result.bg_color=color;result.set_corner_radius_all(radius)
	_solid_styles[cache_key]=result
	return result

func _draw_text_centered(text: String, font_size: int, top: float, height: float, color: Color) -> void:
	var actual_size := font_size
	while actual_size > 16 and _font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, actual_size).x > size.x - 4.0:
		actual_size -= 1
	var width := _font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, actual_size).x
	var baseline := top + (height - _font.get_height(actual_size)) * 0.5 + _font.get_ascent(actual_size)
	var origin := Vector2((size.x - width) * 0.5, baseline)
	draw_string(_font, origin+Vector2.ONE, text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, actual_size, SHADOW)
	draw_string(_font, origin, text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, actual_size, color)

