extends RefCounted
## Shared restrained graphite surfaces. Legacy token names preserve callers;
## BRASS is now a neutral hierarchy tone, while ACCENT is reserved for notices.
const IVORY:=Color("#eeeae2")
const MUTED:=Color("#aeb7c4")
const BRASS:=Color("#b6c2d0")
const ACCENT:=Color("#d9ad74")
const WARNING:=Color("#e29a83")
const SLATE:=Color("#141920")
const PAPER:=Color("#202630")
const FOCUS:=Color("#d4e4f4")
static var _paper:ImageTexture

static func panel_style(compact:bool=false)->StyleBoxFlat:
	var s:=StyleBoxFlat.new()
	s.bg_color=Color(0.070,0.083,0.108,0.96)
	s.set_corner_radius_all(8 if not compact else 5)
	s.set_border_width_all(0)
	s.border_color=Color(0.70,0.77,0.87,0.16)
	s.border_width_top=1
	s.shadow_color=Color(0.008,0.011,0.017,0.38)
	s.shadow_size=14 if not compact else 4
	s.shadow_offset=Vector2(0,5 if not compact else 2)
	s.content_margin_left=20 if not compact else 12
	s.content_margin_right=s.content_margin_left
	s.content_margin_top=16 if not compact else 9
	s.content_margin_bottom=s.content_margin_top
	return s

static func button_style(state:String="normal",compact:bool=false,primary:bool=false)->StyleBoxFlat:
	var s:=StyleBoxFlat.new()
	s.set_corner_radius_all(5)
	s.set_border_width_all(0)
	s.bg_color=IVORY if primary else Color("#252d38")
	if state=="hover":s.bg_color=Color("#faf8f3") if primary else Color("#333f4e")
	elif state=="pressed":s.bg_color=Color("#cbd2db") if primary else Color("#414e60")
	elif state=="disabled":s.bg_color=Color("#1a2029")
	elif state=="focus":
		s.bg_color=Color.TRANSPARENT
		s.border_color=FOCUS
		s.set_border_width_all(2)
		# Focus sits beyond the fill so it remains visible on the pale primary CTA.
		s.expand_margin_left=3;s.expand_margin_right=3
		s.expand_margin_top=3;s.expand_margin_bottom=3
	s.content_margin_left=14 if not compact else 10
	s.content_margin_right=s.content_margin_left
	s.content_margin_top=10 if not compact else 6
	s.content_margin_bottom=s.content_margin_top
	return s

static func style_action(button:Button,primary:bool=false)->void:
	## Optional visual emphasis only. No focus, ordering, action or enabled changes.
	for state in ["normal","hover","pressed","focus","disabled"]:
		button.add_theme_stylebox_override(state,button_style(state,false,primary))
	for state in ["font_color","font_hover_color","font_pressed_color","font_focus_color"]:
		button.add_theme_color_override(state,SLATE if primary else IVORY)
	button.add_theme_color_override("font_disabled_color",Color("#85909f"))

static func apply_theme(theme:Theme)->void:
	theme.set_color("font_color","Label",IVORY)
	theme.set_color("font_color","Button",IVORY)
	theme.set_color("font_hover_color","Button",Color.WHITE)
	theme.set_color("font_focus_color","Button",Color.WHITE)
	theme.set_color("font_pressed_color","Button",IVORY)
	theme.set_color("font_disabled_color","Button",Color("#85909f"))
	for state in ["normal","hover","pressed","focus","disabled"]:
		theme.set_stylebox(state,"Button",button_style(state))

static func paper_texture()->Texture2D:
	if _paper!=null:return _paper
	var image:=Image.create(64,64,false,Image.FORMAT_RGBA8)
	# Retain the cached API for existing modal TextureRects, without decorative
	# parchment noise or tinted overlays across readable content.
	image.fill(Color.TRANSPARENT)
	_paper=ImageTexture.create_from_image(image)
	return _paper

class ShelterGlyph extends Control:
	## Rest is a base activity, not an invented inventory item.
	func _init()->void:mouse_filter=Control.MOUSE_FILTER_IGNORE
	func _draw()->void:
		var center:=size*.5
		draw_set_transform(center)
		draw_colored_polygon(PackedVector2Array([Vector2(-25,-4),Vector2(0,-25),Vector2(25,-4),Vector2(20,2),Vector2(0,-14),Vector2(-20,2)]),Color("#b6c2d0"))
		draw_rect(Rect2(-18,0,36,25),Color("#eeeae2"))
		draw_rect(Rect2(-7,7,14,18),Color("#252d38"))
		draw_rect(Rect2(-27,29,54,2),Color(0.66,0.72,0.81,0.30))
		draw_set_transform(Vector2.ZERO)

class InteractionPrompt extends Label:
	## The native Label text remains authoritative for main/tests/accessibility.
	## Drawing is rebuilt by Label's own text invalidation, without frame polling.
	var _surface:=StyleBoxFlat.new()
	var _keycap:=StyleBoxFlat.new()
	func _init()->void:
		mouse_filter=Control.MOUSE_FILTER_IGNORE
		focus_mode=Control.FOCUS_NONE
		add_theme_color_override("font_color",Color.TRANSPARENT)
		add_theme_color_override("font_outline_color",Color.TRANSPARENT)
		add_theme_constant_override("outline_size",0)
		add_theme_font_size_override("font_size",20)
		_surface.bg_color=Color(0.06,0.075,0.10,0.91)
		_surface.set_corner_radius_all(6)
		_surface.border_width_top=1;_surface.border_color=Color(0.70,0.77,0.87,0.16)
		_keycap.bg_color=Color("#eeeae2")
		_keycap.set_corner_radius_all(4)
	func get_presentation()->Dictionary:
		var raw:=text.strip_edges()
		var key:=""
		var body:=raw
		if raw.begins_with("E "):
			key="E";body=raw.substr(2).strip_edges()
		return {"raw":text,"key":key,"body":body,"visible":not raw.is_empty()}
	func _draw()->void:
		var data:=get_presentation()
		if not data.visible:return
		var font:=get_theme_font("font")
		var font_size:=20
		var action_width:=font.get_string_size(data.body,HORIZONTAL_ALIGNMENT_LEFT,-1,font_size).x
		var key_width:=46.0 if data.key!="" else 0.0
		var available:=size.x-key_width-28
		# True lines retain item/status text instead of shrinking below 16px.
		var lines:=PackedStringArray([data.body])
		if action_width>available:
			lines=PackedStringArray()
			var current:=""
			for letter in str(data.body):
				if current!="" and font.get_string_size(current+letter,HORIZONTAL_ALIGNMENT_LEFT,-1,font_size).x>available:
					lines.append(current);current=""
				current+=letter
			if current!="":lines.append(current)
		var width:=minf(action_width,available)+key_width+28
		var height:=46.0+(lines.size()-1)*26.0
		var rect:=Rect2(Vector2((size.x-width)*.5,0),Vector2(width,height))
		draw_style_box(_surface,rect)
		var cursor:=rect.position+Vector2(14,0)
		if data.key!="":
			var cap:=Rect2(cursor+Vector2(0,7),Vector2(32,32))
			draw_style_box(_keycap,cap)
			draw_string(font,cap.position+Vector2(10,24),data.key,HORIZONTAL_ALIGNMENT_LEFT,-1,22,Color("#141920"))
			cursor.x+=46
		for i in range(lines.size()):
			draw_string(font,cursor+Vector2(0,29+i*26),lines[i],HORIZONTAL_ALIGNMENT_LEFT,available,20,Color("#eeeae2"))
