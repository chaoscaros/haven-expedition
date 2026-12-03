extends Control
## Compact top-corner instrument. Immediate values, smoothly following cosmetic arcs.
const FieldUI=preload("res://scripts/field_ui.gd")

const CELL_SIZE := Vector2(54.0, 98.0)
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
	custom_minimum_size=Vector2(86,98) if key=="health" else CELL_SIZE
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
		"number_font_size":28 if key=="health" else 18,"label_font_size":16,"indicator":"arc",
		"visible_label":warning if not warning.is_empty() else title
	}

func _draw() -> void:
	if _font == null:
		_font = ThemeDB.fallback_font
	if _number_font==null:_number_font=_font
	var primary:=key=="health"
	var accent := CRITICAL if value < 10.0 else (Color("#e5bc7b") if value < 25.0 else (Color("#9fbda9") if primary else INK))
	var center:=Vector2(size.x*.5,41 if primary else 31)
	var radius:=34.0 if primary else 21.0
	draw_circle(center,radius+3,Color(0.025,0.04,0.045,0.52),true,-1,true)
	draw_arc(center,radius,PI*.65,PI*2.35,64,Color(0.72,0.78,0.79,0.20),3 if primary else 2,true)
	if display_value>0.01:
		draw_arc(center,radius,PI*.65,PI*.65+PI*1.7*display_value/100.0,64,accent,4 if primary else 2,true)
	var readout := get_readout()
	if primary:
		draw_set_transform(center+Vector2(0,-14),0,Vector2(.38,.38))
		_draw_solid_icon(accent)
		draw_set_transform(Vector2.ZERO)
		_draw_number(readout.number_text,28,center+Vector2(0,16),INK)
	else:
		draw_set_transform(center,0,Vector2(.57,.57))
		_draw_solid_icon(accent)
		draw_set_transform(Vector2.ZERO)
		_draw_number(readout.number_text,18,Vector2(size.x*.5,73),accent)
	_draw_text_centered(readout.visible_label,16,78,20,accent if value<25 else MUTED)

func _draw_number(text:String,font_size:int,center_baseline:Vector2,color:Color)->void:
	var width:=_number_font.get_string_size(text,HORIZONTAL_ALIGNMENT_LEFT,-1,font_size).x
	var origin:=center_baseline-Vector2(width*.5,0)
	draw_string_outline(_number_font,origin,text,HORIZONTAL_ALIGNMENT_LEFT,-1,font_size,3,SHADOW)
	draw_string(_number_font,origin,text,HORIZONTAL_ALIGNMENT_LEFT,-1,font_size,color)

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

