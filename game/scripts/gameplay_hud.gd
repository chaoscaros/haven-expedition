extends Control
## Quiet screen-edge scrims. No individual cloudy boxes, screen reads or polling.
const FieldUI=preload("res://scripts/field_ui.gd")
var groups:Array=[]
var accent:Control
var _soft:ImageTexture

func _init()->void:
	mouse_filter=Control.MOUSE_FILTER_IGNORE
	focus_mode=Control.FOCUS_NONE

func configure(region_groups:Array,task_accent:Control)->void:
	groups=region_groups
	accent=task_accent
	if _soft==null:
		var image:=Image.create(2,64,false,Image.FORMAT_RGBA8)
		for y in range(64):
			var opacity:=0.30*pow(1.0-float(y)/63.0,1.8)
			for x in 2:image.set_pixel(x,y,Color(0.025,0.035,0.05,opacity))
		_soft=ImageTexture.create_from_image(image)
	for group in groups:
		for control:Control in group:
			if not control.visibility_changed.is_connected(queue_redraw):control.visibility_changed.connect(queue_redraw)
			if not control.resized.is_connected(queue_redraw):control.resized.connect(queue_redraw)
	queue_redraw()

func _group_visible(index:int)->bool:
	if index>=groups.size():return false
	for control:Control in groups[index]:
		if control.is_visible_in_tree():return true
	return false

func _draw()->void:
	if _soft==null:return
	if _group_visible(0) or _group_visible(1):
		draw_texture_rect(_soft,Rect2(0,0,size.x,190),false)
	if _group_visible(2) or _group_visible(3):
		draw_set_transform(Vector2(0,size.y),0,Vector2(1,-1))
		draw_texture_rect(_soft,Rect2(0,0,size.x,170),false)
		draw_set_transform(Vector2.ZERO)
	if is_instance_valid(accent) and accent.is_visible_in_tree():
		var rect:=accent.get_global_rect()
		draw_circle(rect.position+Vector2(-12,10),2.2,FieldUI.BRASS,true,-1,true)
