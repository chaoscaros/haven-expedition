extends Button
## Same Button actions/focus/text contract; a small shared keycap is presentation only.
var shortcut_hint := ""
var caption_color := Color("#d0d6d5")
const INK := Color("#eeeae2")
const SHADOW := Color(0.015,0.025,0.035,0.96)
var keycap := StyleBoxFlat.new()

func _init() -> void:
	add_theme_font_size_override("font_size",18)
	for state in ["font_color","font_hover_color","font_pressed_color","font_focus_color"]:
		add_theme_color_override(state,Color.TRANSPARENT)
	add_theme_color_override("font_shadow_color",Color.TRANSPARENT)
	add_theme_color_override("font_outline_color",Color.TRANSPARENT)
	add_theme_constant_override("outline_size",0)
	for state in ["normal","hover","pressed"]:
		var surface := StyleBoxFlat.new()
		surface.bg_color=Color(0.035,0.055,0.063,0.0 if state=="normal" else 0.28 if state=="hover" else 0.5)
		surface.set_corner_radius_all(3)
		add_theme_stylebox_override(state,surface)
	var focus := StyleBoxFlat.new()
	focus.bg_color=Color.TRANSPARENT
	focus.border_color=INK
	focus.set_border_width_all(2)
	focus.set_corner_radius_all(3)
	add_theme_stylebox_override("focus",focus)
	keycap.bg_color=Color(0.025,0.04,0.05,0.52)
	keycap.border_color=Color(0.88,0.91,0.89,0.72)
	keycap.set_border_width_all(1)
	keycap.set_corner_radius_all(3)
	mouse_default_cursor_shape=Control.CURSOR_POINTING_HAND

func get_caption() -> String:
	return text.replace(shortcut_hint,"").strip_edges().replace("    "," · ").replace("   "," · ") if not shortcut_hint.is_empty() else text

func _draw() -> void:
	if shortcut_hint.is_empty():return
	var font := get_theme_font("font")
	var caption := get_caption()
	var key_width := 34.0 if shortcut_hint.length()>1 else 28.0
	var caption_width := font.get_string_size(caption,HORIZONTAL_ALIGNMENT_LEFT,-1,18).x
	var group_width := key_width+10+caption_width
	var left := maxf(6,(size.x-group_width)*0.5) if alignment!=HORIZONTAL_ALIGNMENT_LEFT else 6.0
	var top := (size.y-28)*0.5
	draw_style_box(keycap,Rect2(left,top,key_width,28))
	var key_text_width := font.get_string_size(shortcut_hint,HORIZONTAL_ALIGNMENT_LEFT,-1,16).x
	var baseline := top+14+(font.get_ascent(16)-font.get_descent(16))*0.5
	draw_string(font,Vector2(left+(key_width-key_text_width)*0.5,baseline),shortcut_hint,HORIZONTAL_ALIGNMENT_LEFT,-1,16,INK)
	baseline=top+14+(font.get_ascent(18)-font.get_descent(18))*0.5
	var at := Vector2(left+key_width+10,baseline)
	var color := INK if is_hovered() or has_focus() else caption_color
	draw_string_outline(font,at,caption,HORIZONTAL_ALIGNMENT_LEFT,size.x-at.x-6,18,2,SHADOW)
	draw_string(font,at,caption,HORIZONTAL_ALIGNMENT_LEFT,size.x-at.x-6,18,color)
