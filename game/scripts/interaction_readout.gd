extends Label
## Retain the authoritative Label.text contract; only the presentation is custom.
var _keycap:=StyleBoxFlat.new()
var compact_controls:=false
var align_left:=false
const INK:=Color("#eeeae2")
const SHADOW:=Color(0.015,0.025,0.035,0.96)
const FONT_SIZE:=18

func _init()->void:
	mouse_filter=Control.MOUSE_FILTER_IGNORE
	focus_mode=Control.FOCUS_NONE
	add_theme_color_override("font_color",Color.TRANSPARENT)
	add_theme_color_override("font_outline_color",Color.TRANSPARENT)
	add_theme_constant_override("outline_size",0)
	add_theme_font_size_override("font_size",FONT_SIZE)
	_keycap.bg_color=Color(0.025,0.04,0.05,0.52)
	_keycap.set_corner_radius_all(3)
	_keycap.set_border_width_all(1)
	_keycap.border_color=Color(0.88,0.91,0.89,0.72)

func get_presentation()->Dictionary:
	var raw:=text.strip_edges()
	var key:="E" if raw.begins_with("E ") else ""
	return {"raw":text,"key":key,"body":raw.substr(2).strip_edges() if key!="" else raw,"visible":not raw.is_empty()}

func get_display_groups()->Array:
	var groups:Array=[]
	for fragment in text.split("·",false):
		var phrase:String=fragment.strip_edges()
		if compact_controls and (phrase.begins_with("E ") or phrase.begins_with("X ")):continue
		phrase=phrase.replace("移动鼠标观察","鼠标观察") if compact_controls else phrase
		var key:=""
		for candidate in ["WASD","空格","E","X","B"]:
			if phrase.begins_with(candidate+" "):
				key=candidate
				phrase=phrase.substr(candidate.length()).strip_edges()
				break
		if not phrase.is_empty():groups.append({"key":key,"body":phrase})
	return groups

func get_draw_layout()->Array:
	var font:=get_theme_font("font")
	var rows:Array=[]
	var row:Array=[]
	var width:=0.0
	var available:=maxf(32,size.x-12)
	for group in get_display_groups():
		var key_width:float=maxf(28,font.get_string_size(group.key,HORIZONTAL_ALIGNMENT_LEFT,-1,16).x+12) if not str(group.key).is_empty() else 0.0
		var prefix:=key_width+10 if key_width>0 else 0.0
		var lines:=PackedStringArray()
		var current:=""
		for letter in str(group.body):
			if not current.is_empty() and font.get_string_size(current+letter,HORIZONTAL_ALIGNMENT_LEFT,-1,FONT_SIZE).x>available-prefix:
				lines.append(current);current=""
			current+=letter
		if not current.is_empty():lines.append(current)
		for i in lines.size():
			var item_width:=font.get_string_size(lines[i],HORIZONTAL_ALIGNMENT_LEFT,-1,FONT_SIZE).x+prefix
			if not row.is_empty() and width+20+item_width>available:
				rows.append({"items":row,"width":width});row=[];width=0.0
			if not row.is_empty():width+=20
			row.append({"key":group.key if i==0 else "","body":lines[i],"x":width,"prefix":prefix,"key_width":key_width})
			width+=item_width
			if i<lines.size()-1:
				rows.append({"items":row,"width":width});row=[];width=0.0
	if not row.is_empty():rows.append({"items":row,"width":width})
	return rows

func _draw()->void:
	var font:=get_theme_font("font")
	var rows:=get_draw_layout()
	for i in rows.size():
		var row:Dictionary=rows[i]
		var origin:=Vector2(0 if align_left else (size.x-row.width)*.5,i*34)
		for item in row.items:
			var at:=origin+Vector2(item.x,0)
			if not str(item.key).is_empty():
				draw_style_box(_keycap,Rect2(at,Vector2(item.key_width,28)))
				var key_width:=font.get_string_size(item.key,HORIZONTAL_ALIGNMENT_LEFT,-1,16).x
				draw_string(font,at+Vector2((item.key_width-key_width)*.5,14+(font.get_ascent(16)-font.get_descent(16))*.5),item.key,HORIZONTAL_ALIGNMENT_LEFT,-1,16,INK)
			var baseline:=at+Vector2(item.prefix,14+(font.get_ascent(FONT_SIZE)-font.get_descent(FONT_SIZE))*.5)
			draw_string_outline(font,baseline,item.body,HORIZONTAL_ALIGNMENT_LEFT,-1,FONT_SIZE,2,SHADOW)
			draw_string(font,baseline,item.body,HORIZONTAL_ALIGNMENT_LEFT,-1,FONT_SIZE,Color("#c6cfcd") if compact_controls else INK)
