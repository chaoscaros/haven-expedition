extends Control
## Bearing is supplied by the gameplay camera; no input, polling or invented headings.
var heading := 0.0
var target_relative := 0.0
var target_visible := false
const INK := Color("#eeeae2")
const MUTED := Color("#c6cfcd")
const TARGET := Color("#dab881")
const SHADOW := Color(0.015,0.025,0.035,0.96)

func _init()->void:
	mouse_filter=Control.MOUSE_FILTER_IGNORE
	focus_mode=Control.FOCUS_NONE

func set_bearing(camera_yaw:float,relative:float,show_target:bool)->void:
	if not is_finite(camera_yaw) or not is_finite(relative):return
	var next_heading:=fposmod(-rad_to_deg(camera_yaw),360.0)
	var next_relative:float=-rad_to_deg(relative)
	if is_equal_approx(heading,next_heading) and is_equal_approx(target_relative,next_relative) and target_visible==show_target:return
	heading=next_heading
	target_relative=next_relative
	target_visible=show_target
	queue_redraw()

func get_readout()->Dictionary:
	return {"heading":heading,"target_relative":target_relative,"target_visible":target_visible}

func _text(text:String,origin:Vector2,font_size:int,color:Color)->void:
	var font:=get_theme_font("font")
	var width:=font.get_string_size(text,HORIZONTAL_ALIGNMENT_LEFT,-1,font_size).x
	var position:=origin-Vector2(width*.5,0)
	draw_string_outline(font,position,text,HORIZONTAL_ALIGNMENT_LEFT,-1,font_size,2,SHADOW)
	draw_string(font,position,text,HORIZONTAL_ALIGNMENT_LEFT,-1,font_size,color)

func _draw()->void:
	var middle:=size.x*.5
	var pixels:=size.x/120.0
	for tick in range(-12,13):
		var bearing:=floori(heading/10.0)*10+tick*10
		var delta:=wrapf(float(bearing)-heading,-180.0,180.0)
		if absf(delta)>57.0:continue
		var x:=middle+delta*pixels
		var alpha:=clampf((60.0-absf(delta))/16.0,0.0,1.0)
		var long_tick:=posmod(bearing,30)==0
		var color:=Color(MUTED,alpha*.85)
		draw_line(Vector2(x,27),Vector2(x,33 if long_tick else 30),Color(SHADOW,alpha),3,true)
		draw_line(Vector2(x,27),Vector2(x,33 if long_tick else 30),color,1,true)
		if posmod(bearing,90)==0:
			_text(["北","东","南","西"][posmod(bearing/90,4)],Vector2(x,22),18,Color(INK,alpha))
		elif long_tick:
			_text(str(posmod(bearing,360)),Vector2(x,21),14,Color(MUTED,alpha*.9))
	draw_colored_polygon(PackedVector2Array([Vector2(middle-3,0),Vector2(middle+3,0),Vector2(middle,5)]),INK)
	if target_visible:
		var tx:=middle+clampf(target_relative,-57.0,57.0)*pixels
		var diamond:=PackedVector2Array([Vector2(tx,37),Vector2(tx+3,41),Vector2(tx,45),Vector2(tx-3,41)])
		draw_colored_polygon(diamond,TARGET)
