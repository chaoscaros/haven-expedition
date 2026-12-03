extends SceneTree
## Production HUD, explicit presentation fixtures and real viewport input.
## No scene, save writes, rendered-art or driving claims.
const HUD=preload("res://scripts/hud.gd")
const ART=preload("res://scripts/item_art.gd")
var hud
var view
var checks := 0
var failures: Array[String]=[]
var events: Array=[]
var layouts: Array=[]
var completed: Array[String]=[]

func _initialize()->void:call_deferred("run")

func check(condition:bool,message:String)->void:
	checks+=1
	if not condition:failures.append(message);printerr("FAIL: ",message)

func settle()->void:
	for ignored in 5:await process_frame

func press(code:int)->void:
	var event := InputEventKey.new()
	event.keycode=code
	event.physical_keycode=code
	event.pressed=true
	root.push_input(event,true)
	event=event.duplicate()
	event.pressed=false
	root.push_input(event,true)

func fixture()->Dictionary:
	return {"title":"行装与货舱","subtitle":"随身补给与车上物资 · 基地库存需回家查看","weight":48.25,"capacity":120.0,"reserved_weight":3.0,"fuel":34.5,"vehicle":{"power":83,"mobility":40,"electrical":96},"base_action":{"label":"基地整备","command":"base","payload":"service","enabled":false,"reason":"请先返回养护站。"},"items":[
		{"id":"food","label":"食物饮水套装","category":"supplies","icon":"food","quantity":3,"description":"密封口粮与饮水，出发前的基本补给。","use":"使用一份恢复食物、饮水各 30。","unit_weight":null,"total_weight":null,"weight_note":"与工具统一预留 3 kg，不按剩余份数减重。","actions":[{"label":"使用一份补给","command":"eat","enabled":true}]},
		{"id":"repair_kit","label":"应急修理包","category":"supplies","icon":"kit","quantity":2,"description":"用于抢修车辆系统。","use":"维修最低的系统。","actions":[{"label":"修理最弱系统","command":"repair","enabled":false,"reason":"请靠近工程车 6 米以内。"}]},
		{"id":"F","label":"备用燃料","category":"supplies","icon":"fuel","quantity":2.5,"description":"与油箱余量分开计量。","use":"每次最多向油箱补入 20 点。","unit_weight":0.25,"total_weight":0.625,"actions":[{"label":"给工程车加油","command":"portable_refuel","enabled":true}]},
		{"id":"S","label":"废金属","category":"materials","icon":"metal","quantity":11,"description":"回收的金属。","use":"回家卸货后用于建设。","unit_weight":2,"total_weight":22,"actions":[]},
		{"id":"M","label":"机械件","category":"materials","icon":"mechanical","quantity":2,"unit_weight":3,"total_weight":6},
		{"id":"E","label":"电气件","category":"materials","icon":"electrical","quantity":4,"unit_weight":1,"total_weight":4},
		{"id":"P","label":"建材包","category":"materials","icon":"boards","quantity":4,"unit_weight":1,"total_weight":4},
		{"id":"winch_drum","label":"绞盘卷筒","category":"equipment","icon":"winch","quantity":1,"description":"已固定在货舱中的回收设备。","use":"卸货后安装 G1 绞盘。","unit_weight":8,"total_weight":8},
		{"id":"electric_hoist","label":"电动葫芦","category":"equipment","icon":"hoist","quantity":1,"unit_weight":18,"total_weight":18},
		{"id":"machine","label":"机床模块","category":"equipment","icon":"machine","quantity":1,"unit_weight":90,"total_weight":90}
	]}

func run()->void:
	root.content_scale_mode=Window.CONTENT_SCALE_MODE_DISABLED
	root.content_scale_size=Vector2i.ZERO
	root.size=Vector2i(1280,720)
	hud=HUD.new()
	root.add_child(hud)
	hud.setup()
	hud.set_process(false)
	hud.action.connect(func(command:String,payload:Variant):events.append([command,payload]))
	view=hud.inventory_view
	await test_model_and_input()
	test_item_art()
	await test_filters_and_update()
	await test_disabled_details()
	await test_shipping_first_screen()
	await test_layouts()
	await test_modal_lifecycle()
	check(completed==["input","art","update","layout","lifecycle"],"every UI test section completes")
	var report={"headless":true,"checks":checks,"failures":failures,"layouts":layouts,"scope":"Production HUD and real viewport keyboard/mouse event dispatch with presentation fixtures; actual imported atlas mapping and shared resource checks. No rendering or gameplay acceptance, no player saves.","source_hashes":{"hud":FileAccess.get_sha256("res://scripts/hud.gd"),"inventory_view":FileAccess.get_sha256("res://scripts/inventory_view.gd"),"item_art":FileAccess.get_sha256("res://scripts/item_art.gd"),"atlas":FileAccess.get_sha256(ART.ATLAS_PATH)}}
	var file=FileAccess.open("res://../evidence/inventory-ui-test.json",FileAccess.WRITE)
	if file:file.store_string(JSON.stringify(report,"\t"));file.close()
	else:check(false,"report opens")
	print("INVENTORY_UI_TEST: %d checks, %d failures" % [checks,failures.size()])
	hud.queue_free()
	await process_frame
	quit(0 if failures.is_empty() else 1)

func test_model_and_input()->void:
	var model=fixture()
	var before=JSON.stringify(model)
	hud.show_inventory(model)
	await settle()
	check(hud.modal_kind=="inventory" and hud.modal.visible,"dedicated inventory retains modal shell")
	check(hud.inventory_dimmer.visible,"dedicated inventory darkens the world behind the panel")
	check(JSON.stringify(model)==before,"presentation leaves source model unchanged")
	check(view.card_buttons.size()==10,"all fixture items have selectable cards")
	check(view.quantity_text(12.0)=="12" and view.quantity_text(2.5)=="2.5", "integer material quantities and fractional fuel use readable formatting")
	check(view.selected_id=="food" and root.gui_get_focus_owner()==view.card_buttons.food,"opening focuses first selected item")
	check(view.weight_label.text.contains("48.3") and view.weight_label.text.contains("120"),"weight readout uses model values")
	check(view.load_note.text.contains("3.0"),"reserved supply mass is disclosed")
	check(view.weight_detail.text.contains("统一预留 3 kg"),"supply weight is not fabricated per bundle")
	check(view.vehicle_bars.mobility.value==40 and view.vehicle_title.text.contains("34.5"),"vehicle conditions and fuel use model values")
	check(within(view.action_buttons[0].get_global_rect(),hud.modal.get_global_rect()),"primary item action is visible before scrolling details")
	check(not view.detail_scroll.is_ancestor_of(view.action_buttons[0]),"primary operation stays outside long-description scroll area")
	press(KEY_ENTER)
	check(events==[["eat",null]],"Enter dispatches current enabled supply operation exactly once")
	press(KEY_RIGHT)
	check(view.selected_id=="repair_kit","right arrow selects next card")
	check(view.reason_labels.any(func(label):return label.text=="请靠近工程车 6 米以内。"),"disabled reason is rendered as visible text")
	check(view.action_buttons[0].disabled,"unavailable repair is visibly disabled")
	press(KEY_SPACE)
	check(events.size()==1,"Space cannot dispatch unavailable action")
	press(KEY_DOWN)
	check(view.selected_id=="E","down arrow advances one four-column grid row")
	press(KEY_UP)
	check(view.selected_id=="repair_kit","up arrow returns one four-column grid row")
	press(KEY_RIGHT)
	check(view.selected_id=="F","right arrow selects fuel")
	check(view.weight_detail.text.contains("0.25") and view.weight_detail.text.contains("0.63"),"fractional fuel mass is represented")
	press(KEY_SPACE)
	check(events.back()==["portable_refuel",null] and events.size()==2,"Space sends portable refuel once")
	check(view.card_buttons.F.get_theme_stylebox("focus") is StyleBoxFlat,"cards expose a visible focus border")
	check(view.card_buttons.F.get_theme_stylebox("focus").border_width_left>=2,"focus border remains distinct")
	completed.append("input")

func test_item_art()->void:
	check(ART.atlas is Texture2D,"real imported item atlas is loaded")
	if ART.atlas==null:return
	var dimensions: Vector2=ART.atlas.get_size()
	check(dimensions.x>1000 and dimensions.y>500,"item art has enough source resolution for thumbnails and inspection")
	var regions: Array[Rect2]=[]
	for kind in ART.KINDS:
		var region: Rect2=ART.atlas_region(kind,dimensions)
		check(region.has_area() and Rect2(Vector2.ZERO,dimensions).encloses(region),"atlas item region is nonempty and in bounds: "+kind)
		for previous in regions:check(not previous.intersects(region),"item regions do not overlap")
		regions.append(region)
	check(ART.atlas_region("food",dimensions).position==Vector2.ZERO,"food starts the first atlas row")
	check(ART.atlas_region("electrical",dimensions).position.is_equal_approx(Vector2(0,dimensions.y/2)),"electrical starts the second atlas row")
	check(ART.atlas_region("machine",dimensions).end.is_equal_approx(dimensions),"machine reaches the final atlas edge without truncating fractional cells")
	check(ART.atlas_region("unknown",dimensions)==Rect2(),"unknown item does not display another item's texture")
	var shared_id=ART.atlas.get_instance_id()
	for id in view.card_buttons:
		var art=view.card_buttons[id].get_node("ItemArt")
		check(art.get_script()==ART and art.kind in ART.KINDS,"card uses actual atlas art: "+id)
	view.select_item("machine")
	check(view.hero_art.get_script()==ART and view.hero_art.kind=="machine" and view.hero_art.inspection,"inspection uses the same real machine image")
	check(view.hero_art.custom_minimum_size.y>=120,"inspection image retains useful size while description precedes it")
	check(ART.atlas.get_instance_id()==shared_id,"switching inspection reuses one atlas resource")
	view.select_item("food")
	check(view.card_buttons.food.get_node("ItemArt").modulate==Color.WHITE,"stocked item art retains original material colors")
	check(view.card_buttons.food.get_node("Surface").selected,"selection uses independent surface detail around the item")
	completed.append("art")

func test_filters_and_update()->void:
	view.select_category("equipment")
	await settle()
	check(view.visible_ids==["winch_drum","electric_hoist","machine"],"equipment classification filters actual item identities")
	view.select_item("machine")
	view.card_buttons.machine.grab_focus()
	var model=fixture()
	model.items[9].quantity=2
	hud.show_inventory(model)
	await settle()
	check(view.category=="equipment" and view.selected_id=="machine","refresh preserves category and stable selection by ID")
	check(root.gui_get_focus_owner()==view.card_buttons.machine,"refresh restores keyboard focus to selected identity")
	model.items.remove_at(9)
	hud.show_inventory(model)
	await settle()
	check(view.selected_id=="winch_drum" and not view.card_buttons.has("machine"),"removed selected item falls back to valid remaining card")
	model.items=model.items.filter(func(item):return item.category!="equipment")
	hud.show_inventory(model)
	await settle()
	check(view.empty_label.visible and view.selected_id.is_empty(),"empty equipment category has explicit empty state")
	check(view.detail_title.text=="货舱待装载","empty selection cannot retain removed equipment details")
	view.select_category("all")
	check(not view.selected_id.is_empty(),"switching back from empty category selects a valid item")
	model.items=[]
	hud.show_inventory(model)
	await settle()
	check(view.card_buttons.is_empty() and view.empty_label.visible,"entirely empty inventory renders without phantom cards")
	completed.append("update")

func within(inner:Rect2,outer:Rect2)->bool:
	return outer.grow(1).encloses(inner)

func test_disabled_details()->void:
	root.size=Vector2i(800,720)
	view.select_category("all")
	var model=fixture()
	var reason:="请靠近工程车 6 米以内。当前系统已达到应急维修上限；需要返回养护站完整维修，库存不会提前扣除。"
	model.items[1].actions[0].reason=reason
	hud.show_inventory(model)
	view.select_item("repair_kit")
	await settle()
	check(view.category_buttons.supplies.text=="补给  3","filter count is derived from actual item categories")
	var reason_label:Label=view.reason_labels[0]
	check(reason_label.text==reason and reason_label.visible,"full disabled reason remains readable text")
	check(within(reason_label.get_global_rect(),hud.modal.get_global_rect()),"multi-line reason remains inside narrow modal")
	check(not view.detail_scroll.is_ancestor_of(reason_label),"disabled reason stays with fixed operation rather than scrolling out of sight")
	check(within(view.action_buttons[0].get_global_rect(),hud.modal.get_global_rect()),"disabled operation remains visible beside reason")
	var before:=events.size()
	view.card_buttons.repair_kit.grab_focus()
	press(KEY_ENTER)
	check(events.size()==before,"disabled operation cannot dispatch through keyboard")
	model.items[1].actions[0].enabled=true
	model.items[1].actions[0].reason=""
	hud.show_inventory(model)
	await settle()
	check(view.selected_id=="repair_kit" and root.gui_get_focus_owner()==view.card_buttons.repair_kit,"availability refresh preserves selection and keyboard identity")
	check(not view.reason_labels.any(func(label):return label.text==reason),"obsolete item reason is removed while independent base availability remains truthful")
	var button:Button=view.action_buttons[0]
	var fill:Color=button.get_theme_stylebox("normal").bg_color.srgb_to_linear()
	var ink:Color=button.get_theme_color("font_color").srgb_to_linear()
	var lum_fill:=fill.r*.2126+fill.g*.7152+fill.b*.0722
	var lum_ink:=ink.r*.2126+ink.g*.7152+ink.b*.0722
	check((maxf(lum_fill,lum_ink)+.05)/(minf(lum_fill,lum_ink)+.05)>=4.5,"enabled primary action has independently readable text contrast")

func test_shipping_first_screen()->void:
	root.content_scale_mode=Window.CONTENT_SCALE_MODE_CANVAS_ITEMS
	root.content_scale_size=Vector2i(1440,810)
	root.size=Vector2i(1280,720)
	view.select_category("all")
	var model:=fixture()
	model.items=model.items.slice(0,7)
	model.items[0].actions[0].enabled=false
	model.items[0].actions[0].reason="食物与饮水充足，暂时无需使用。"
	model.base_action.reason="返回养护站后可卸货、制作和整备。"
	hud.show_inventory(model)
	view.select_item("food")
	await settle()
	view.item_scroll.scroll_vertical=0
	view.detail_scroll.scroll_vertical=0
	await settle()
	for id in view.visible_ids:
		check(within(view.card_buttons[id].get_global_rect(),view.item_scroll.get_global_rect()),"shipping 720p shows complete card including second-row name: "+id)
	check(within(view.description_label.get_global_rect(),view.detail_scroll.get_global_rect()),"shipping first screen exposes selected item description before image")
	check(within(view.action_buttons[0].get_global_rect(),hud.modal.get_global_rect()),"shipping selected operation stays on screen")
	root.content_scale_mode=Window.CONTENT_SCALE_MODE_DISABLED
	root.content_scale_size=Vector2i.ZERO
	await settle()

func test_layouts()->void:
	for dimensions in [Vector2i(1280,720),Vector2i(1280,800),Vector2i(800,720)]:
		root.size=dimensions
		await settle()
		view.select_category("all")
		var model=fixture()
		model.weight=168.0
		model.capacity=160.0
		model.items[9].label="在工业场回收并装车的超长精密机床模块名称"
		model.items[9].description="长描述用于检查详情自然换行且可滚动。".repeat(25)
		hud.show_inventory(model)
		view.select_item("machine")
		await settle()
		var viewport_rect=Rect2(Vector2.ZERO,Vector2(dimensions))
		check(within(hud.modal.get_global_rect(),viewport_rect),"modal remains within %s"%dimensions)
		check(within(view.get_global_rect(),hud.modal.get_global_rect()),"inventory body remains inside modal %s"%dimensions)
		check(view.load_note.text.contains("已超出"),"overload has text as well as color")
		check(view.detail_scroll.get_v_scroll_bar().max_value>view.detail_scroll.size.y,"long item details can scroll")
		check(view.item_scroll.get_v_scroll_bar().max_value>view.item_scroll.size.y,"full card grid can scroll")
		check(view.item_scroll.get_h_scroll_bar().max_value<=view.item_scroll.size.x+1,"card grid has no horizontal scroll")
		check(view.detail_scroll.get_h_scroll_bar().max_value<=view.detail_scroll.size.x+1,"detail text has no horizontal scroll")
		check(view.grid.columns==(4 if dimensions.x>=1000 else 3),"card column count follows available width")
		check(within(view.vehicle_strip.get_global_rect(),hud.modal.get_global_rect()),"bottom vehicle strip stays visible")
		for button in view.category_buttons.values():check(button.size.y>=44,"category target >=44px at %s"%dimensions)
		for button in view.card_buttons.values():check(button.size.y>=44,"card target >=44px at %s"%dimensions)
		view.card_buttons.machine.grab_focus()
		view.item_scroll.ensure_control_visible(view.card_buttons.machine)
		await settle()
		check(within(view.card_buttons.machine.get_global_rect(),view.item_scroll.get_global_rect()),"last selected card scrolls fully into view")
		layouts.append({"viewport":str(dimensions),"modal":str(hud.modal.get_global_rect()),"body":str(view.size),"detail_scroll":str(view.detail_scroll.size),"card_scroll":str(view.item_scroll.size)})
	completed.append("layout")

func test_modal_lifecycle()->void:
	root.size=Vector2i(1280,720)
	await settle()
	view.select_category("all")
	hud.show_inventory(fixture())
	view.select_item("food")
	await settle()
	hud.toast("已经使用补给，剩余 2 份。")
	check(hud.modal_notice.visible and hud.modal_notice.text.contains("剩余 2"),"existing in-modal action feedback stays visible")
	await settle()
	check(within(view.get_global_rect(),view.get_parent().get_parent().get_global_rect()),"inventory body fits outer scroll area with action notice present")
	check(hud.blocks_world_pointer(view.card_buttons.food.get_global_rect().get_center()),"inventory card area blocks world pointer")
	var before=events.size()
	var button=view.action_buttons[0]
	await settle()
	var mouse := InputEventMouseButton.new()
	mouse.position=button.get_global_rect().get_center()
	mouse.global_position=mouse.position
	mouse.button_index=MOUSE_BUTTON_LEFT
	mouse.pressed=true
	root.push_input(mouse,true)
	mouse=mouse.duplicate()
	mouse.pressed=false
	root.push_input(mouse,true)
	check(events.size()==before+1 and events.back()[0]=="eat","real mouse click emits enabled action once")
	var identity=view.get_instance_id()
	hud.show_panel("pause","暂停","",[])
	await settle()
	check(not view.visible and view.get_parent()==hud.root,"switching panel detaches and hides inventory safely")
	check(not hud.inventory_dimmer.visible,"switching to another modal removes inventory backdrop")
	hud.show_inventory(fixture())
	await settle()
	check(view.get_instance_id()==identity and view.selected_id=="food","reopening reuses persistent view and stable choice")
	hud.close_panel()
	check(not hud.modal.visible and not view.is_visible_in_tree(),"closing modal hides inventory and its controls")
	check(not hud.inventory_dimmer.visible,"closing inventory removes backdrop")
	completed.append("lifecycle")
