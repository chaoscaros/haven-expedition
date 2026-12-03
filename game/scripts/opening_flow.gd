extends RefCounted
## Scene interaction adapter. The simulation remains the authority for ownership and inventory.
const PART_NAMES={"power":"电源组件","fuel_line":"供油组件","starter":"启动燃料"}
const TITLES=preload("res://scripts/opening_sites.gd").TITLES
const PART_WEIGHT=preload("res://scripts/opening_model.gd").PART_WEIGHT
var game
var storage:="backpack"

func setup(owner_node)->void:
	game=owner_node

func near(key:String)->bool:
	if not game.opening_sites.points.has(key):return false
	var point:Vector3=game.opening_sites.points[key].position
	if key=="truck":point=game.truck.position
	return not game.driving and game.player.position.distance_to(point)<4.8

func cargo_accessible()->bool:
	return game.sim.vehicle_owned() and (game.driving or game.player.position.distance_to(game.truck.position)<6.0 or (game._at_base() and Vector2(game.truck.position.x,game.truck.position.z).length()<65.0))

func show_site(key:String)->void:
	if not near(key):game.hud.toast("走到现场后再操作。");return
	var p:Dictionary=game.sim.state.progression
	if key=="truck" and not p.discovered:game._result(game.sim.opening_action("diagnose"))
	var rows:Array=[]
	var intro="随身背包 %.1f / 20 kg · 可以随时返回住所"%game.sim.backpack_weight()
	match key:
		"truck":
			intro="统一检修台 · 已安装项目会随存档保存。部件可一次带齐，也可分次安装。"
			for part in PART_NAMES:
				var status="已安装" if p.installed[part] else "已带在身上" if p.parts[part] else "尚未取得"
				rows.append({"heading":PART_NAMES[part]+" / "+status})
				if not p.installed[part]:
					rows.append({"label":"安装"+PART_NAMES[part],"command":"opening","payload":{"command":"install","part":part},"disabled":not p.parts[part],"reason":"按地图标记寻找部件；先取得手工具。" if not p.parts[part] else ""})
					if not p.parts[part]:rows.append({"label":"标记来源","command":"navigate","payload":"opening_"+part})
			rows.append({"label":"检查并启动主车","command":"opening","payload":{"command":"start"},"disabled":p.vehicle_owned or not (p.installed.power and p.installed.fuel_line and p.installed.starter),"reason":"三项安装完成后启动。"})
		"bulk":
			intro="这些整捆建材超过步行搬运能力。取得主车后回来，第一次运输就能用于扩建基地。"
			rows.append({"label":"装车运回建材","command":"opening","payload":{"command":"bulk"},"disabled":not p.vehicle_owned or p.bulk_collected,"reason":"需要主车停在托盘附近。"})
		"trailer":
			intro="检查轮组、解除驻地固定，再把主车倒入前方挂接标线。挂接后亲自拖回养护站。"
			rows.append({"heading":"固定已解除" if p.trailer_released else "轮组检查与固定解除"})
			rows.append({"label":"检查轮组并解除固定","command":"opening","payload":{"command":"release_trailer"},"disabled":p.trailer_released or not game.sim.state.upgrades.G1,"reason":"先在基地安装 G1 绞盘，取得基础拖挂能力。"})
			rows.append({"label":"连接主车并回收车厢","command":"opening","payload":{"command":"recover_trailer"},"disabled":not p.trailer_released or p.trailer_recovered,"reason":"主车需停进挂接标线并朝向出口。"})
		_:
			var collected=bool(p.get("supply_collected",false)) if key=="supply" else bool(p.tools) if key=="tools" else bool(p.parts.get(key,false)) or bool(p.installed.get(key,false))
			intro+="\n"+("应急食水和普通材料；回家存放后可再来搜集。" if key=="supply" else "维修专用物品，不会被普通建造配方消耗。")
			rows.append({"label":"已收好" if collected else "搜集"+TITLES.get(key,key),"command":"opening","payload":{"command":key},"disabled":collected})
			if key in PART_NAMES and not p.tools:rows.append({"label":"先去取手工具","command":"navigate","payload":"opening_tools"})
	rows.append({"label":"查看随身背包","command":"inventory_storage","payload":"backpack"})
	game._open_cursor()
	game.hud.show_panel("opening",TITLES.get(key,key),intro,rows)

func act(payload:Dictionary)->void:
	if not game.started or not game.busy.is_empty() or game.build_mode:return
	var command=str(payload.get("command",""))
	if command in ["deposit","backpack_to_cargo","cargo_to_backpack","refuel_backpack"]:
		if command=="deposit" and not game._at_base():game.hud.toast("回到养护站后存放背包材料。");return
		if command!="deposit" and not cargo_accessible():game.hud.toast("靠近主车后才能转移货物或加油。");return
		game.sim.state.at_base=game._at_base()
		game._result(game.sim.opening_action(command,payload))
		game._sync_opening()
		game._show_inventory()
		return
	var key=command
	if command in ["diagnose","install","start"]:key="truck"
	elif command in ["release_trailer","recover_trailer"]:key="trailer"
	if not near(key):game.hud.toast("必须走到对应物资或检修点旁操作。");return
	if command in ["bulk","release_trailer","recover_trailer"]:
		if not game.sim.vehicle_owned() or absf(game.speed)>0.15 or game.truck.position.distance_to(game.opening_sites.points[key].position)>18:
			game.hud.toast("先把已修复的主车开到现场，停稳后下车。");return
	if command=="recover_trailer":
		var error:String=game.opening_sites.docking_error(game.truck.global_transform)
		if not error.is_empty():game.hud.toast(error);return
	var preview=game.Simulation.new()
	preview.state=game.sim.state.duplicate(true)
	var check:Dictionary=preview.opening_action(command,payload)
	if not check.ok:game._result(check);return
	if command=="diagnose":game._result(game.sim.opening_action(command,payload));show_site(key);return
	var seconds=8.0 if command in ["install","release_trailer","bulk"] else 4.0
	game.busy={"kind":"opening","command":command,"payload":payload.duplicate(true),"key":key,"origin":game.player.position,"remaining":seconds,"total":seconds}
	game._close_panel()
	game.hud.toast("正在处理 · 可观察周围，Esc 可取消且不消耗物品。")

func finish(work:Dictionary)->void:
	if not near(str(work.key)):game.hud.toast("已离开现场，物品没有消耗。");return
	if work.command in ["bulk","release_trailer","recover_trailer"]:
		if not game.sim.vehicle_owned() or absf(game.speed)>0.15 or game.truck.position.distance_to(game.opening_sites.points[work.key].position)>18.0:
			game.hud.toast("主车已离开或未停稳，作业没有扣除物品。");return
	if work.command=="recover_trailer":
		var error:String=game.opening_sites.docking_error(game.truck.global_transform)
		if not error.is_empty():game.hud.toast(error);return
		var preview=game.Simulation.new()
		preview.state=game.sim.state.duplicate(true)
		var check:Dictionary=preview.opening_action("recover_trailer",work.payload)
		if not check.ok:game._result(check);return
		error=game.caravan_visual.can_configure(preview.state.caravan,game.opening_sites.trailer_collision_rids())
		if not error.is_empty():game.hud.toast(error);return
	game.sim.state.at_base=game._at_base()
	var result:Dictionary=game.sim.opening_action(str(work.command),work.payload)
	game._result(result)
	if not result.ok:return
	game.navigation_target=""
	game._sync_opening()
	if work.command=="recover_trailer":game._sync_caravan(true)
	game._save(false)
	if work.command=="start":
		game.navigation_target="base"
		game.hud.toast("主车启动了。靠近驾驶室按 E，上车后沿道路开回家。")
	elif work.command in ["install","release_trailer"]:show_site(str(work.key))

func inventory_model()->Dictionary:
	var sim=game.sim
	var accessible=cargo_accessible()
	if storage=="cargo" and not accessible:storage="backpack"
	var cargo=storage=="cargo"
	var contents:Dictionary=sim.state.cargo if cargo else sim.state.backpack
	var items:Array=[]
	var transfer="cargo_to_backpack" if cargo else "backpack_to_cargo"
	var icons={"S":"metal","M":"mechanical","E":"electrical","P":"boards","F":"fuel"}
	if not cargo:
		items.append({"id":"pack","label":"轻便背包","category":"equipment","icon":"kit","quantity":1,"description":"背包本体和基础随身小物。","use":"20kg总容量包含背包自重、食水、工具与维修组件。","unit_weight":1.0,"total_weight":1.0,"actions":[]})
		items.append({"id":"food","label":"食物饮水套装","category":"supplies","icon":"food","quantity":sim.state.food_bundles,"description":"随身口粮和饮水。","use":"使用一份恢复食物与水分各30。","unit_weight":0.5,"total_weight":float(sim.state.food_bundles)*0.5,"actions":[game._inventory_action("eat","使用一份")]})
		if sim.state.repair_kits>0:items.append({"id":"repair_kit","label":"应急修理包","category":"supplies","icon":"kit","quantity":sim.state.repair_kits,"description":"用于主车应急抢修，需在车旁使用。","use":"恢复最弱系统至40%或60%；完整维修回基地进行。","unit_weight":0.5,"total_weight":float(sim.state.repair_kits)*0.5,"actions":[game._inventory_action("repair","抢修最弱系统")]})
		if sim.state.progression.tools:items.append({"id":"tools","label":"手工具","category":"equipment","icon":"kit","quantity":1,"description":"修车与现场拆装工具。","use":"检修界面自动使用，不消耗。","unit_weight":1.0,"total_weight":1.0,"actions":[]})
		for part in PART_NAMES:
			if sim.state.progression.parts[part]:items.append({"id":part,"label":PART_NAMES[part],"category":"equipment","icon":"fuel" if part=="starter" else "electrical" if part=="power" else "mechanical","quantity":1,"description":"已放入保护夹层。","use":"在故障主车的检修台安装；撤回仍然保留。","unit_weight":PART_WEIGHT[part],"total_weight":PART_WEIGHT[part],"actions":[]})
	for resource in contents:
		var count=float(contents[resource])
		if count<=0:continue
		var actions:Array=[]
		if accessible:actions.append({"command":"opening","label":"取一份到背包" if cargo else "转一份到货舱","enabled":true,"payload":{"command":transfer,"resource":resource,"amount":1}})
		if resource=="F" and accessible:actions.append({"command":"portable_refuel" if cargo else "opening","label":"给主车加油","enabled":true,"payload":null if cargo else {"command":"refuel_backpack"}})
		items.append({"id":resource,"label":game.NAMES[resource],"category":"supplies" if resource=="F" else "materials","icon":icons[resource],"quantity":count,"description":"位于"+("主车货舱" if cargo else "随身背包"),"use":"回到基地存放后可用于建设。","unit_weight":float(sim.balance.resources[resource].kg),"total_weight":count*float(sim.balance.resources[resource].kg),"actions":actions})
	if cargo:
		items.append({"id":"cargo_tools","label":"车载固定工具","category":"equipment","icon":"kit","quantity":1,"description":"随车绑带和固定工具预留重量。","use":"常驻主车，占用3kg货舱，独立于随身背包。","unit_weight":3.0,"total_weight":3.0,"actions":[]})
		var old:Dictionary=game._legacy_inventory_model()
		for item:Dictionary in old.items:
			if str(item.id) in sim.state.cargo_unique or str(item.id)=="salvage_plan":items.append(item)
	var extras:Array=[{"command":"inventory_storage","label":"查看随身背包" if cargo else "查看主车货舱","enabled":cargo or accessible,"reason":"取得主车并靠近后可打开货舱。","payload":"backpack" if cargo else "cargo"}]
	if game._at_base():extras.append({"command":"opening","label":"存放背包材料到基地","enabled":true,"payload":{"command":"deposit"}})
	return {"title":"主车货舱" if cargo else "随身背包","subtitle":"货舱只有靠近主车或同在基地时可用。" if cargo else "普通材料可存放基地；维修专用物品随身保护。","storage_label":"主车货舱" if cargo else "随身背包","weight":sim.cargo_weight() if cargo else sim.backpack_weight(),"capacity":sim.cargo_capacity() if cargo else 20.0,"reserved_weight":0.0,"items":items,"vehicle":sim.state.vehicle,"fuel":sim.state.fuel,"vehicle_owned":sim.vehicle_owned(),"extra_actions":extras,"base_action":game._inventory_action("base","基地整备")}
