extends VBoxContainer
## Player-facing carriage selection and floor plan. Simulation owns all mutations.
signal action(command:String,payload:Variant)
const UI=preload("res://scripts/field_ui.gd")
const LABELS={"bed":"折叠床","locker":"储物柜","desk":"旅行书桌","lamp":"舱内灯","rack":"外挂货架","awning":"遮雨棚"}
var selected_button:Button

func _label(value:String,parent:Node,font_size:int=16,color:Color=UI.IVORY)->Label:
	var label=Label.new()
	label.text=value
	label.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	label.add_theme_font_size_override("font_size",font_size)
	label.add_theme_color_override("font_color",color)
	parent.add_child(label)
	return label

func _button(value:String,parent:Node,command:String,payload:Variant,disabled:bool=false,selected:bool=false)->Button:
	var button=Button.new()
	button.text=value
	button.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	button.custom_minimum_size.y=44
	button.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	button.disabled=disabled
	button.toggle_mode=selected
	button.button_pressed=selected
	button.set_meta("command",command)
	button.set_meta("payload",payload)
	UI.style_action(button)
	parent.add_child(button)
	button.pressed.connect(func():action.emit(command,payload))
	return button

func configure(model:Dictionary)->void:
	name="CaravanView"
	custom_minimum_size.y=495
	size_flags_horizontal=Control.SIZE_EXPAND_FILL
	add_theme_constant_override("separation",12)
	_label("主车  →  "+str(model.chain),self,18,UI.ACCENT)
	_label(str(model.status),self,15,UI.MUTED)
	var body=HBoxContainer.new()
	body.add_theme_constant_override("separation",20)
	add_child(body)
	var list=VBoxContainer.new()
	list.custom_minimum_size.x=168
	list.add_theme_constant_override("separation",8)
	body.add_child(list)
	_label("车厢编组",list,17)
	var scroll=ScrollContainer.new()
	scroll.custom_minimum_size=Vector2(170,295)
	scroll.horizontal_scroll_mode=ScrollContainer.SCROLL_MODE_DISABLED
	scroll.follow_focus=true
	list.add_child(scroll)
	var items=VBoxContainer.new()
	items.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	items.add_theme_constant_override("separation",8)
	scroll.add_child(items)
	for car:Dictionary in model.cars:
		_button("%02d 号 · %d 层\n%s"%[car.id,car.floors,"随车" if car.attached else "停放基地"],items,"caravan_select",{"id":car.id},false,int(car.id)==int(model.id))
	_button(("领取旧车厢" if model.get("legacy",true) else "前往维修站回收") if not model.claimed else "制造新车厢",list,"caravan_cmd",{"command":"claim" if not model.claimed else "add"},not model.editable or (not model.get("legacy",true) and (not model.claimed or not model.get("workshop",false))))
	_label("首节：在维修站 B 现场回收\n后续：需工坊，金属8 / 机械2 / 建材6" if not model.get("legacy",true) else "首节免费领取\n后续：金属8 / 机械2 / 建材6",list,14,UI.MUTED)
	var center=VBoxContainer.new()
	center.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	center.add_theme_constant_override("separation",12)
	body.add_child(center)
	if model.cars.is_empty():
		_label("把第一节车厢接到工程车后面",center,23)
		_label(("先安装 G1 绞盘，再到维修站 B 回收首厢。拖回基地后就能添置家具和展开。" if not model.get("legacy",true) else "在基地领取旧车厢，再选择楼层、添置家具。\n各节车厢可以独立加层和收展，布置随车厢保存。"),center,18,UI.MUTED)
		return
	var car:Dictionary=model.car
	var floors=HBoxContainer.new()
	floors.add_theme_constant_override("separation",7)
	center.add_child(floors)
	for f in range(int(car.floors)):
		_button("%d 层"%(f+1),floors,"caravan_select",{"id":car.id,"floor":f},false,int(model.floor)==f)
	_button("车外",floors,"caravan_select",{"id":car.id,"floor":-1},false,int(model.floor)==-1)
	_label("车头方向 ↑  ·  点击安装位布置" if int(model.floor)>=0 else "外挂安装位 · 随车厢收纳",center,15,UI.MUTED)
	var plan=GridContainer.new()
	plan.name="FloorPlan"
	plan.columns=3 if int(model.floor)>=0 else 2
	plan.add_theme_constant_override("h_separation",10)
	plan.add_theme_constant_override("v_separation",10)
	center.add_child(plan)
	for row in range(3 if int(model.floor)>=0 else 1):
		for side in range(2):
			var slot=row+side*3 if int(model.floor)>=0 else side
			var kind=""
			for furniture:Dictionary in car.furniture:
				if int(furniture.floor)==int(model.floor) and int(furniture.slot)==slot:kind=str(furniture.kind)
			var slot_button=_button(("左" if side==0 else "右")+str(row+1)+"\n"+LABELS.get(kind,"空安装位"),plan,"caravan_select",{"id":car.id,"floor":model.floor,"slot":slot},false,int(model.slot)==slot)
			slot_button.custom_minimum_size=Vector2(132,70)
			if int(model.slot)==slot:selected_button=slot_button
			if side==0 and int(model.floor)>=0:
				var aisle=_label("通道" if row==1 else "│",plan,15,UI.MUTED)
				aisle.horizontal_alignment=HORIZONTAL_ALIGNMENT_CENTER
				aisle.custom_minimum_size.x=48
	var operations=GridContainer.new()
	operations.columns=2
	operations.add_theme_constant_override("h_separation",8)
	operations.add_theme_constant_override("v_separation",8)
	center.add_child(operations)
	_button("进入这一层",operations,"caravan_enter",{"id":car.id,"floor":maxi(0,int(model.floor))},not model.near)
	_button("收起车厢" if car.deployed else "展开车厢",operations,"caravan_cmd",{"command":"deploy","id":car.id,"value":not car.deployed},not model.near)
	_button("加建一层",operations,"caravan_cmd",{"command":"floor","id":car.id},not model.editable or int(car.floors)>=3 or (not model.get("legacy",true) and not model.get("workshop",false)))
	_button("脱挂停放" if car.attached else "挂接车尾",operations,"caravan_cmd",{"command":"detach" if car.attached else "attach","id":car.id},not model.editable)
	_button("向车头移动",operations,"caravan_cmd",{"command":"forward","id":car.id},not model.editable or not car.attached)
	_button("向车尾移动",operations,"caravan_cmd",{"command":"backward","id":car.id},not model.editable or not car.attached)
	var details=VBoxContainer.new()
	details.custom_minimum_size.x=245
	details.add_theme_constant_override("separation",8)
	body.add_child(details)
	_label("安装位详情",details,18)
	if int(model.slot)<0:
		_label("先点选平面图中的一个位置。中央通道保留通行。",details,16,UI.MUTED)
	else:
		_label(("车外" if int(model.floor)<0 else "%d 层"%(int(model.floor)+1))+" · 安装位 %d"%(int(model.slot)+1),details,16,UI.ACCENT)
		var chosen=""
		for furniture:Dictionary in car.furniture:
			if int(furniture.floor)==int(model.floor) and int(furniture.slot)==int(model.slot):chosen=str(furniture.kind)
		if chosen.is_empty():
			for spec in model.catalog:
				var payload={"command":"place","id":car.id,"floor":model.floor,"slot":model.slot,"kind":spec.kind}
				_button(str(spec.label)+"\n"+str(spec.cost),details,"caravan_cmd",payload,not model.editable)
		else:
			_label(LABELS.get(chosen,chosen),details,20)
			_label(str(model.descriptions.get(chosen,"")),details,15,UI.MUTED)
			_button("拆下并返还材料",details,"caravan_cmd",{"command":"remove","id":car.id,"floor":model.floor,"slot":model.slot},not model.editable)
			if chosen=="bed":_button("小睡两分钟 · 补给1",details,"caravan_cmd",{"command":"rest","id":car.id},not model.near)
	_label("加层：金属6 / 机械1 / 建材8\n柜子与外挂货架扩充共享货舱。\n布置和编组在基地进行。",details,14,UI.MUTED)
	if selected_button!=null:selected_button.grab_focus.call_deferred()
