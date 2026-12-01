extends Control
## One imported transparent atlas, shared by card thumbnails and inspection art.
const ATLAS_PATH := "res://assets/ui/inventory_items.png"
const KINDS := ["food","kit","fuel","metal","mechanical","electrical","boards","winch","hoist","machine"]
static var atlas: Texture2D
var kind := "food"
var inspection := false

func _ready()->void:
	mouse_filter=Control.MOUSE_FILTER_IGNORE
	texture_filter=CanvasItem.TEXTURE_FILTER_LINEAR
	if atlas==null and ResourceLoader.exists(ATLAS_PATH):
		atlas=load(ATLAS_PATH) as Texture2D
	queue_redraw()

static func atlas_region(item_kind:String,dimensions:Vector2)->Rect2:
	var index := KINDS.find(item_kind)
	if index<0 or dimensions.x<=0 or dimensions.y<=0:return Rect2()
	var cell := dimensions/Vector2(5,2)
	return Rect2(Vector2(index%5,index/5)*cell,cell)

func _draw()->void:
	if inspection:
		# Static display well: subdued engineering marks keep attention on the item.
		var center := size*0.5
		draw_set_transform(center+Vector2(0,size.y*0.28),0,Vector2(1,0.22))
		for radius in [70,58,46]:draw_circle(Vector2.ZERO,float(radius),Color(0,0,0,0.09))
		draw_set_transform(Vector2.ZERO)
		for side in [-1,1]:
			var x: float=center.x+float(side)*minf(118,size.x*0.4)
			draw_line(Vector2(x,16),Vector2(x,size.y-16),Color(0.54,0.62,0.62,0.14),1,true)
			for y in [24,size.y-24]:draw_line(Vector2(x,y),Vector2(x-side*8,y),Color(0.72,0.64,0.5,0.35),1,true)
	if atlas==null or kind not in KINDS:
		# Deliberate missing-art placeholder, never presented as a real item image.
		draw_rect(Rect2(size*0.5-Vector2(16,12),Vector2(32,24)),Color("#879591"),false,1)
		return
	var region := atlas_region(kind,atlas.get_size())
	var inset := Vector2(3,3) if inspection else Vector2(6,3)
	var available := (size-inset*2).max(Vector2.ONE)
	var ratio := minf(available.x/region.size.x,available.y/region.size.y)
	var image_size := region.size*ratio
	draw_texture_rect_region(atlas,Rect2((size-image_size)*0.5,image_size),region)
