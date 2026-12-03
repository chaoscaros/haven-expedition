class_name HavenSimulation
extends RefCounted
## Deterministic simulation. Only explicit calls advance time; no scene dependency.

const SCHEMA_VERSION := 1
const CaravanModel = preload("res://scripts/caravan_model.gd")
const OpeningModel = preload("res://scripts/opening_model.gd")
const CaravanWeather = preload("res://scripts/weather_model.gd")
const MATERIALS := ["S", "M", "E", "P"]
const RESOURCES := ["S", "M", "E", "P", "F"]
const UPGRADE_KEYS := ["G1", "G2", "workshop", "G3"]
const UNIQUE_IDS := ["winch_drum", "electric_hoist", "machine"]
const LABELS := {"S":"废金属", "M":"机械件", "E":"电气件", "P":"建材包", "F":"燃料", "winch_drum":"绞盘卷筒", "electric_hoist":"电动葫芦", "machine":"机床模块", "G1":"绞盘", "G2":"吊臂与货架", "G3":"效率改装", "workshop":"精密工坊", "repair_kit":"修理包", "floor":"地板", "wall":"墙面", "door":"门", "roof":"屋顶", "post":"立柱"}
const PART_COSTS := {"floor":{"S":1,"P":1}, "wall":{"P":1}, "door":{"S":1,"P":1}, "roof":{"P":1}, "post":{"P":1}}
const BUILD_COSTS := PART_COSTS
const RECIPE_COSTS := {"G1":{"S":8,"M":2,"E":1}, "G2":{"S":12,"M":4,"E":2}, "workshop":{"S":8,"M":2,"E":2}, "G3":{"S":10,"M":3,"E":3}, "repair_kit":{"S":2,"M":1}}
const VEHICLE_REPAIR_COST := {"S":2,"M":1,"E":1}
const FACILITY_COSTS := {"fuel_rack":{"S":4,"P":4}, "service_bench":{"S":4,"M":1,"P":4}}
const FACILITY_LABELS := {"fuel_rack":"备用燃料架", "service_bench":"车辆养护台"}
const MAX_EXPOSED_COLD_RATE := 10.0
const MAX_SHELTER_REDUCTION := 0.65
const SALVAGE_PLANS := {
	"A":{"title":"建材回收", "reward":{"S":6,"P":12}, "seconds":18},
	"B":{"title":"机械回收", "reward":{"S":6,"M":6}, "seconds":24},
	"C":{"title":"电气回收", "reward":{"S":6,"M":2,"E":6}, "seconds":30}
}
const MAX_SALVAGE_COUNTER := 100000000

var balance: Dictionary = {}
var state: Dictionary = {}

func _init() -> void:
	var parsed = JSON.parse_string(FileAccess.get_file_as_string("res://data/balance.json"))
	if parsed is Dictionary:
		balance = parsed
	new_game()

func new_game() -> void:
	var empty_cargo := {"S":0,"M":0,"E":0,"P":0,"F":0.0}
	state = {
		"materials":{"S":2,"M":0,"E":0,"P":2}, "base_fuel":8.0, "fuel":0.0,
		"cargo":empty_cargo, "cargo_unique":[], "stored_unique":[],
		"upgrades":{"G1":false,"G2":false,"workshop":false,"G3":false},
		"sites":{}, "stats":{"health":100.0,"warmth":100.0,"food":100.0,"water":100.0,"energy":100.0},
		"vehicle":{"power":100.0,"mobility":100.0,"electrical":100.0},
		"buildings":[], "facilities":{}, "repair_kits":0, "food_bundles":2, "heater_minutes":float(balance.base_heating.initial_minutes),
		"elapsed":0.0, "complete":false, "recovery_count":0, "next_building_id":1,
		"salvage_plan":{}, "salvage_completed":0, "next_salvage_id":1,
		"caravan":CaravanModel.empty_state(),
		"progression":OpeningModel.initial(), "backpack":OpeningModel.empty_pack(),
		"at_base":true, "recovery_pending":false, "winch_cleared":false, "last_message":"先在养护站落脚，再步行寻找补给和手工具。废弃工地的工程车需要修复。"
	}
	for outing in balance.get("outings", []):
		state.sites[outing.id] = {"remaining":outing.reward.duplicate(true), "unique_taken":false, "prepared":false}

func _result(ok: bool, message: String) -> Dictionary:
	state.last_message = message
	return {"ok":ok,"message":message}

func _outing(site_id: String) -> Dictionary:
	for entry in balance.get("outings", []):
		if entry.id == site_id:
			return entry
	return {}

func cargo_weight() -> float:
	# Conservatively reserve the full expedition pack, even after consuming supplies.
	var weight := 3.0
	for resource in RESOURCES:
		weight += float(state.cargo.get(resource, 0)) * float(balance.resources[resource].kg)
	for unique in state.cargo_unique:
		weight += _unique_weight(unique)
	var plan: Dictionary = state.get("salvage_plan", {})
	if plan.get("phase", "") == "loaded":
		weight += _salvage_weight(str(plan.site))
	return weight

func cargo_capacity() -> float:
	return (160.0 if state.upgrades.G2 else 120.0) + CaravanModel.capacity_bonus(state.get("caravan", CaravanModel.empty_state()))

func vehicle_owned() -> bool:
	return OpeningModel.owned(state)

func backpack_weight() -> float:
	return OpeningModel.backpack_weight(state, balance.resources)

func backpack_capacity() -> float:
	return 20.0

func weather_elapsed() -> float:
	if OpeningModel.legacy(state): return float(state.elapsed)
	if not state.progression.homecoming: return minf(120.0, float(state.elapsed))
	return maxf(0.0, float(state.elapsed) - float(state.progression.weather_origin))

func opening_action(command: String, payload: Dictionary = {}) -> Dictionary:
	# Pure transactions never infer proximity from a submitted payload. The scene
	# checks distance/parking/work before calling this entry point.
	if not _valid_state(state): return _result(false, "当前进度数据异常，本次操作未改变物资。")
	var before: Dictionary = state.duplicate(true)
	var result := _opening_apply(command, payload)
	if result.ok and not _valid_state(state):
		state = before
		return _result(false, "背包容量不足或进度冲突，物品仍留在原处；回家存放物资后再来。")
	state.last_message = result.message
	return result

func _opening_apply(command: String, payload: Dictionary) -> Dictionary:
	if not state.has("progression"):
		state.progression = OpeningModel.initial(true)
		state.backpack = OpeningModel.empty_pack()
	var p: Dictionary = state.progression
	match command:
		"supply":
			if p.supply_collected: return _result(false, "这趟出门已收过补给，请先回基地存放。")
			for resource in OpeningModel.SUPPLY:
				state.backpack[resource] += OpeningModel.SUPPLY[resource]
			if int(state.food_bundles) < 6: state.food_bundles += 1
			p.supply_collected = true
			return _result(true, "近郊补给放入背包：回基地存放材料，食水留在随身包。以后缺油仍可徒步来取。")
		"tools":
			if p.tools: return _result(false, "手工具已经随身携带。")
			p.tools = true
			return _result(true, "已取得手工具和维修记录：废弃工地有一辆可修复的工程车。")
		"power", "fuel_line", "starter":
			if not p.tools: return _result(false, "需要先到林场棚取得手工具。")
			if p.parts[command] or p.installed[command]: return _result(false, "这件专用组件已取得，不会重复生成。")
			p.parts[command] = true
			return _result(true, "%s已放进任务工具袋；不会被建造配方消耗，也不会在撤回时丢失。" % OpeningModel.PART_NAMES[command])
		"diagnose":
			if p.vehicle_owned: return _result(false, "工程车已经修复，可在基地维修保养。")
			p.discovered = true
			return _result(true, "检修记录：恢复供电、连接供油管路并装入启动油罐。三项可以一次带齐。")
		"install":
			var part := str(payload.get("part", ""))
			if not OpeningModel.PARTS.has(part): return _result(false, "没有这个维修项目。")
			if not p.discovered or not p.tools: return _result(false, "先检查车辆，并取得手工具。")
			if p.installed[part]: return _result(false, "这一项已经安装，无需重复消耗。")
			if not p.parts[part]: return _result(false, "尚未带来%s。" % OpeningModel.PART_NAMES[part])
			p.parts[part] = false
			p.installed[part] = true
			return _result(true, "%s已安装，检修进度已保留。" % OpeningModel.PART_NAMES[part])
		"start":
			if p.vehicle_owned: return _result(false, "工程车已经属于你，不会重复领取启动燃料。")
			for part in OpeningModel.PARTS:
				if not p.installed[part]: return _result(false, "尚未完成%s安装。" % OpeningModel.PART_NAMES[part])
			p.vehicle_owned = true
			state.fuel = OpeningModel.START_FUEL
			return _result(true, "工程车启动成功！现在可以驾驶回养护站；油箱有12点启动燃料，足够约365米的首次返程。")
		"homecoming":
			if not p.vehicle_owned or not state.at_base: return _result(false, "需要将工程车开回养护站。")
			if p.homecoming: return _result(false, "主车已完成首次返家。")
			p.homecoming = true
			p.weather_origin = float(state.elapsed)
			return _result(true, "工程车已回家。下一步运回近郊建材；天气预报：约6分钟后冷锋接近。")
		"bulk":
			if not p.vehicle_owned or not p.homecoming: return _result(false, "先修好工程车并完成首次返家。")
			if p.bulk_collected: return _result(false, "这批近郊建材已经运走。")
			var weight := 0.0
			for resource in OpeningModel.BULK: weight += float(OpeningModel.BULK[resource]) * float(balance.resources[resource].kg)
			if cargo_weight() + weight > cargo_capacity(): return _result(false, "货舱剩余载重不足，这批物资仍在现场。")
			for resource in OpeningModel.BULK: state.cargo[resource] += OpeningModel.BULK[resource]
			p.bulk_collected = true
			return _result(true, "整批建材已装入主车货舱；回到基地卸货，用来扩建和安装绞盘。")
		"release_trailer":
			if not vehicle_owned() or not state.upgrades.G1: return _result(false, "先取得工程车，并在基地安装G1绞盘与拖挂接口。")
			if state.caravan.starter_claimed: return _result(false, "首节车厢已回收。")
			if p.trailer_released: return _result(false, "轮组已检查，固定装置已解除；将主车开到车厢附近挂接。")
			p.trailer_released = true
			return _result(true, "轮组检查完成，锚定已解除；现在可以挂接这节空车厢。")
		"recover_trailer":
			if not vehicle_owned() or not state.upgrades.G1 or not p.trailer_released: return _result(false, "先安装G1，再在现场检查并解除车厢固定。")
			if state.caravan.starter_claimed: return _result(false, "首节车厢已经回收，不会重复生成。")
			state.caravan.cars.append({"id":1,"floors":1,"attached":true,"deployed":false,"furniture":[]})
			state.caravan.next_id = 2
			state.caravan.starter_claimed = true
			p.trailer_recovered = true
			if state.get("session") is Dictionary: state.session.erase("caravan_poses")
			return _result(true, "首节空车厢已挂接。将它拖回基地，就能布置床柜并展开侧舱。")
		"trailer_home":
			if not state.at_base or not p.trailer_recovered: return _result(false, "需要将首节车厢拖回基地。")
			if p.trailer_home: return _result(false, "首节车厢已登记返家。")
			p.trailer_home = true
			return _result(true, "首节车厢已回家，基础装修与侧展已开放；工坊将解锁加层和追加车厢。")
		"deposit":
			if not state.at_base: return _result(false, "请回养护站存放背包材料。")
			var deposited := false
			for quantity in state.backpack.values(): deposited = deposited or float(quantity) > 0.0
			for resource in MATERIALS:
				state.materials[resource] += int(state.backpack[resource])
				state.backpack[resource] = 0
			state.base_fuel += float(state.backpack.F)
			state.backpack.F = 0.0
			p.supply_collected = false
			_mark_opening_delivery(deposited)
			return _result(true, "背包材料和桶装油已存入基地；手工具、修车组件和食水仍随身携带。")
		"backpack_to_cargo", "cargo_to_backpack":
			if not vehicle_owned(): return _result(false, "尚未取得主车，不能访问车辆货舱。")
			var resource := str(payload.get("resource", ""))
			var amount = payload.get("amount", 1)
			if not RESOURCES.has(resource) or not _number(amount, 0.001, 100000000, resource != "F"): return _result(false, "请选择有效物品和数量。")
			var source: Dictionary = state.backpack if command == "backpack_to_cargo" else state.cargo
			var target: Dictionary = state.cargo if command == "backpack_to_cargo" else state.backpack
			if float(source[resource]) < float(amount): return _result(false, "来源容器中物品不足。")
			source[resource] -= amount
			target[resource] += amount
			return _result(true, "%s已在背包与车辆货舱之间转移。" % LABELS[resource])
		"refuel_backpack":
			if not vehicle_owned(): return _result(false, "先修复并启动工程车。")
			var amount = payload.get("amount", 20.0)
			if not _number(amount, 0.001, 80.0): return _result(false, "加油数量必须为0至80之间的有限数值。")
			var transfer := minf(float(amount), minf(float(state.backpack.F), 80.0 - float(state.fuel)))
			if transfer <= 0.0: return _result(false, "背包没有桶装油，或车辆油箱已满。")
			state.backpack.F -= transfer
			state.fuel += transfer
			return _result(true, "已从背包向油箱补充%.1f点燃料。" % transfer)
	return _result(false, "未知的探索操作。")

func _mark_opening_delivery(delivered: bool) -> void:
	if not delivered or OpeningModel.legacy(state) or not state.progression.bulk_collected:
		return
	# Retreat leaves the actual first haul in the field. Banking unrelated new
	# supplies does not clear that return-and-recover objective.
	for quantity in state.get("recovery_cache", {}).get("cargo", {}).values():
		if float(quantity) > 0.0: return
	state.progression.bulk_delivered = true

func caravan_action(command: String, payload: Dictionary = {}) -> Dictionary:
	# The scene owns parking, occupancy, proximity and deployment clearance.
	# The model owns costs, persistent identity and no-loss capacity transactions.
	if not _valid_state(state):
		return _result(false, "当前数据异常，未修改车厢或物资。")
	if not vehicle_owned(): return _result(false, "先探索并修复工程车，再回收车厢。")
	if not OpeningModel.legacy(state):
		if command == "claim": return _result(false, "首节车厢位于维修站B，需要现场解除固定并挂接。")
		if not state.progression.trailer_home: return _result(false, "先将首节车厢拖回基地，开放装修和收展。")
		if command in ["add", "floor"] and not state.upgrades.workshop: return _result(false, "需要先建立精密工坊，才能制造车厢或加建楼层。")
	if command == "rest":
		return _rest_in_caravan(payload)
	var previous_count: int = state.get("caravan", CaravanModel.empty_state()).cars.size()
	var result: Dictionary = CaravanModel.apply(state, command, payload, cargo_weight(), 160.0 if state.upgrades.G2 else 120.0)
	if result.ok and previous_count != state.caravan.cars.size() and state.get("session") is Dictionary:
		# A roster change invalidates the previous world snapshot. The scene supplies
		# all current poses when saving; do not invent a transform in the pure model.
		state.session.erase("caravan_poses")
	state.last_message = result.message
	return result

func _rest_in_caravan(payload: Dictionary) -> Dictionary:
	if not _number(payload.get("id"), 1, CaravanModel.MAX_ID, true):
		return _result(false, "请选择有效车厢。")
	var car: Dictionary = CaravanModel.get_car(state.get("caravan", CaravanModel.empty_state()), int(payload.id))
	if car.is_empty() or not CaravanModel.has_furniture(car, "bed"):
		return _result(false, "先在这节车厢安装一张折叠床。")
	if not car.attached and not state.at_base:
		return _result(false, "这节车厢停放在基地。")
	if float(state.stats.energy) >= 100.0:
		return _result(false, "精力充足，暂时不需要休息。")
	if int(state.food_bundles) < 1:
		return _result(false, "车厢休息需要1份补给；回到住所休息不需要补给。")
	state.food_bundles -= 1
	# Use bounded slices of the existing weather model so sleep crosses weather
	# transitions naturally; sleeping in a carriage never grants home immunity.
	for i in range(24):
		var conditions: Dictionary = CaravanWeather.sample(weather_elapsed())
		tick(5.0, {"at_base":bool(state.at_base), "heated":bool(car.attached), "cold_rate":conditions.cold_rate, "shelter_factor":0.65})
		if float(state.stats.health) <= 0.0:
			return _result(true, "休息途中失温昏倒，需要撤回住所；野外车厢并非安全基地。")
	state.stats.energy = minf(100.0, float(state.stats.energy) + 25.0)
	return _result(true, "在车厢休息2分钟，恢复精力25，消耗1份补给；燃料、天气与饥渴照常推进。")

func get_objective() -> String:
	return str(_objective().message)

func objective_target() -> String:
	return str(_objective().target)

func _objective() -> Dictionary:
	var opening := OpeningModel.objective(state)
	if not opening.is_empty(): return opening
	var plan: Dictionary = state.get("salvage_plan", {})
	if plan.get("phase", "") == "loaded":
		return {"target":"base", "message":"%s包已装车：回到基地工作台卸货，材料入库后本次计划完成。" % SALVAGE_PLANS[plan.site].title}
	if not state.get("recovery_cache", {}).get("unique", []).is_empty():
		return {"target":"cache", "message":"独特设备留在遗留物资处：开车取回，再返回基地卸货安装。"}
	if not plan.is_empty():
		var title: String = SALVAGE_PLANS[plan.site].title
		match str(plan.phase):
			"assigned": return {"target":str(plan.site), "message":"%s计划：前往%s的零件作业点，完成作业后将整包材料运回基地。" % [title, _outing(plan.site).place]}
			"loaded": return {"target":"base", "message":"%s包已装车：回到基地工作台卸货，材料入库后本次计划完成。" % title}
			"cached": return {"target":"cache", "message":"%s包留在遗留物资处：开车取回，再返回基地卸货。" % title}
	if state.get("recovery_pending", false):
		return {"target":"base", "message":"近郊应急物资已收好：步行返回基地，物资会自动入库。"}
	if state.complete:
		return {"target":"base", "message":"工坊与效率改装已完成。在基地选择建材、机械或电气回收计划，继续扩建和整备避风港。"}
	if state.upgrades.workshop:
		return _upgrade_objective("在精密工坊制作 G3 效率改装，驾驶油耗降低15%。", "G3")
	if state.stored_unique.has("machine"):
		return _upgrade_objective("机床已运回：在基地选择位置建立精密工坊，随后制作 G3。", "workshop")
	if state.cargo_unique.has("machine"):
		return {"target":"base", "message":"将机床运回基地并卸货，建立精密工坊；G2 仍可稍后安装。"}
	if state.cargo_unique.has("winch_drum"):
		return {"target":"base", "message":"绞盘卷筒已装车：回到基地卸货，然后在工作台安装 G1。"}
	if state.stored_unique.has("winch_drum"):
		return _upgrade_objective("绞盘卷筒已入库：在基地工作台安装 G1。", "G1")
	if state.cargo_unique.has("electric_hoist"):
		return {"target":"base", "message":"电动葫芦已装车：回到基地卸货，然后在工作台安装 G2。"}
	if state.stored_unique.has("electric_hoist"):
		return _upgrade_objective("电动葫芦已入库：在基地工作台安装 G2。", "G2")
	if not state.upgrades.G1:
		return {"target":"A", "message":"前往近镇仓库 A，带回绞盘卷筒并安装 G1。"}
	if not state.upgrades.G2:
		return {"target":"B", "message":"前往山坡维修站 B，带回葫芦并安装 G2；也可用手动坡板提前搬运机床。"}
	return {"target":"C", "message":"前往旧工业场 C，将机床运回基地建立精密工坊。"}

func _upgrade_objective(message: String, recipe: String) -> Dictionary:
	var shortage: Dictionary = {}
	for resource in MATERIALS:
		var needed := int(balance.recipes[recipe].cost.get(resource, 0)) - int(state.materials[resource])
		if needed > 0:
			shortage[resource] = needed
	if shortage.is_empty():
		return {"target":"base", "message":message}
	var carried := false
	for resource in shortage:
		carried = carried or int(state.cargo[resource]) > 0
	return {"target":"base" if carried else "recovery", "message":message + " 还缺" + _cost_text(shortage) + ("；先卸下货舱材料，仍不足可走近郊回收补齐。" if carried else "；可走近郊回收补齐，不需要车辆。")}

func _salvage_weight(site: String) -> float:
	var weight := 0.0
	for resource in SALVAGE_PLANS[site].reward:
		weight += float(SALVAGE_PLANS[site].reward[resource]) * float(balance.resources[resource].kg)
	return weight

func salvage_offer(site: String) -> Dictionary:
	if not SALVAGE_PLANS.has(site):
		return {"ok":false, "message":"没有这个回收计划。", "title":"未知计划", "reward":{}, "seconds":0, "weight":0.0}
	var spec: Dictionary = SALVAGE_PLANS[site]
	var unlocked: bool = state.sites[site].unique_taken
	return {"ok":unlocked, "message":"可在基地安排本次回收。" if unlocked else "先实际搬走该地点的独特设备，再安排常规回收。", "title":spec.title, "reward":spec.reward.duplicate(true), "seconds":spec.seconds, "weight":_salvage_weight(site)}

func select_salvage_plan(site: String) -> Dictionary:
	if not vehicle_owned(): return _result(false, "先修复主车，才能安排车辆回收计划。")
	if not state.at_base:
		return _result(false, "请回到基地安排回收计划。")
	var offer := salvage_offer(site)
	if not offer.ok:
		return _result(false, str(offer.message))
	var plan: Dictionary = state.get("salvage_plan", {})
	if not plan.is_empty():
		if plan.phase != "assigned":
			return _result(false, "先运回并卸下当前回收包；遗留的回收包需要先取回。")
		if plan.site == site:
			return _result(true, "当前已经安排这个回收计划。")
	var next_id := int(state.get("next_salvage_id", 1))
	if next_id >= MAX_SALVAGE_COUNTER:
		return _result(false, "回收计划编号已达上限，现有物资保持不变。")
	state.salvage_plan = {"id":next_id, "site":site, "phase":"assigned"}
	state.next_salvage_id = next_id + 1
	return _result(true, "%s计划已安排。前往现场零件作业点，留出%.1f kg货舱空间。" % [offer.title, offer.weight])

func cancel_salvage_plan() -> Dictionary:
	if not state.at_base:
		return _result(false, "请回到基地调整回收计划。")
	var plan: Dictionary = state.get("salvage_plan", {})
	if plan.is_empty() or plan.phase != "assigned":
		return _result(false, "只有尚未装车的回收计划可以取消。")
	state.salvage_plan = {}
	return _result(true, "回收计划已取消，没有消耗物资。")

func load_salvage_plan(site: String) -> Dictionary:
	if not vehicle_owned(): return _result(false, "尚未取得主车，不能装载回收包。")
	if state.at_base:
		return _result(false, "需要前往计划地点完成现场回收。")
	var plan: Dictionary = state.get("salvage_plan", {})
	if plan.is_empty() or plan.phase != "assigned" or plan.site != site:
		return _result(false, "当前没有这个地点的待执行回收计划。")
	var weight := _salvage_weight(site)
	if cargo_weight() + weight > cargo_capacity() + 0.0001:
		return _result(false, "整包回收需要%.1f kg空位，目前余量%.1f kg；物资仍留在现场。" % [weight, cargo_capacity() - cargo_weight()])
	# The scene commits only after real, cancellable on-site work. The sealed
	# package stays separate from loose cargo so its identity survives retreat.
	plan.phase = "loaded"
	return _result(true, "%s包已装车。返回基地卸货后，材料会正式入库。" % SALVAGE_PLANS[site].title)

func cache_salvage_plan() -> Dictionary:
	var plan: Dictionary = state.get("salvage_plan", {})
	if plan.is_empty() or plan.phase != "loaded" or not state.has("recovery_cache"):
		return _result(false, "没有可以留在回收标记处的回收包。")
	plan.phase = "cached"
	return _result(true, "回收包已留在遗留物资处，可开车取回。")

func recover_salvage_plan() -> Dictionary:
	var plan: Dictionary = state.get("salvage_plan", {})
	if plan.is_empty() or plan.phase != "cached" or not state.has("recovery_cache"):
		return _result(false, "遗留物资处没有待取回的回收包。")
	var weight := _salvage_weight(str(plan.site))
	if cargo_weight() + weight > cargo_capacity() + 0.0001:
		return _result(false, "回收包需要%.1f kg空位，当前装不下；回收包继续留在原处。" % weight)
	plan.phase = "loaded"
	return _result(true, "回收包已取回，返回基地卸货即可完成计划。")

func _unique_weight(unique: String) -> float:
	for outing in balance.get("outings", []):
		if outing.unique.id == unique:
			return float(outing.unique.kg)
	return 0.0

func _has_cost(cost: Dictionary) -> bool:
	for resource in cost:
		if int(state.materials.get(resource, 0)) < int(cost[resource]):
			return false
	return true

func _pay(cost: Dictionary) -> void:
	for resource in cost:
		state.materials[resource] -= int(cost[resource])

func _cost_text(cost: Dictionary) -> String:
	var bits: Array[String] = []
	for key in MATERIALS:
		if int(cost.get(key, 0)) > 0:
			bits.append("%s%d" % [LABELS[key], cost[key]])
	return "、".join(bits)

func can_afford(recipe: String) -> bool:
	if recipe in UPGRADE_KEYS and not vehicle_owned(): return false
	if recipe == "repair_kit" and not OpeningModel.legacy(state) and int(state.repair_kits) >= 4: return false
	if recipe == "repair_kit" and not OpeningModel.legacy(state) and backpack_weight() + 0.5 > backpack_capacity(): return false
	if not balance.get("recipes", {}).has(recipe) or recipe == "example_shed":
		return false
	if state.upgrades.get(recipe, false):
		return false
	var spec: Dictionary = balance.recipes[recipe]
	if spec.has("requires") and spec.requires != "starting_workbench" and not state.upgrades.get(spec.requires, false):
		return false
	if spec.has("unique") and not state.stored_unique.has(spec.unique):
		return false
	return _has_cost(spec.cost)

func preview_base_action(command: String, payload: Variant = null) -> Dictionary:
	# Called only when opening/refreshing a service page, never each frame.
	# Use the actual transaction rules on a deep copy so prices, prerequisites
	# and partial refuelling stay consistent without spending or advancing time.
	var preview = get_script().new()
	preview.balance = balance
	preview.state = state.duplicate(true)
	match command:
		"unload":
			var has_cargo: bool = not state.cargo_unique.is_empty() or state.get("salvage_plan", {}).get("phase", "") == "loaded"
			for quantity in state.cargo.values():
				has_cargo = has_cargo or float(quantity) > 0.0
			return preview.unload() if has_cargo else preview._result(false,"货舱已空，回收物资后再来卸货。")
		"refuel": return preview.refuel(20.0)
		"vehicle_repair":
			var damaged := false
			for health in state.vehicle.values(): damaged = damaged or float(health) < 100.0
			return preview.repair_vehicle() if damaged else preview._result(false,"动力、行走和电气系统均完好。")
		"rest": return preview.rest()
		"eat": return preview.eat()
		"heater": return preview.refuel_heater()
		"craft": return preview.craft(str(payload))
		_: return preview._result(false,"未知整备操作。")

func craft(recipe: String) -> Dictionary:
	if recipe in UPGRADE_KEYS and not vehicle_owned(): return _result(false, "先探索并修复主车，随后才能安装工程升级。")
	if recipe == "repair_kit" and not OpeningModel.legacy(state) and int(state.repair_kits) >= 4: return _result(false, "随身最多携带4个应急修理包，为手工具、补给和任务组件保留空间。")
	if recipe == "repair_kit" and not OpeningModel.legacy(state) and backpack_weight() + 0.5 > backpack_capacity(): return _result(false, "背包没有空间放修理包，请先存放材料。")
	if not state.at_base:
		return _result(false, "请回到基地工作台制作。")
	if not balance.get("recipes", {}).has(recipe) or recipe == "example_shed":
		return _result(false, "请用自由建造逐块搭建棚子。")
	if state.upgrades.get(recipe, false):
		return _result(false, "这项升级已经安装，无需重复制作。")
	var spec: Dictionary = balance.recipes[recipe]
	if spec.has("requires") and spec.requires != "starting_workbench" and not state.upgrades.get(spec.requires, false):
		return _result(false, "需要先安装精密工坊。")
	if spec.has("unique") and not state.stored_unique.has(spec.unique):
		return _result(false, "需要将%s运回基地并卸货。" % LABELS[spec.unique])
	if not _has_cost(spec.cost):
		return _result(false, "材料不足，需要：%s。" % _cost_text(spec.cost))
	_pay(spec.cost)
	if recipe == "repair_kit":
		state.repair_kits += 1
	else:
		state.upgrades[recipe] = true
		if spec.has("unique"):
			state.stored_unique.erase(spec.unique)
	state.complete = bool(state.upgrades.workshop and state.upgrades.G3)
	return _result(true, "%s已完成。" % LABELS[recipe])

func site_prepared(site_id: String) -> bool:
	if not state.sites.has(site_id):
		return false
	var site: Dictionary = state.sites[site_id]
	return site.get("prepared", site.unique_taken) == true

func prepare_site(site_id: String) -> Dictionary:
	if not state.sites.has(site_id):
		return _result(false, "未找到这个拆卸地点。")
	if site_prepared(site_id):
		return _result(true, "设备已经拆卸就绪，无需重复作业。")
	# The scene commits this only after its cancellable on-site work completes.
	state.sites[site_id].prepared = true
	return _result(true, "%s的设备已拆卸就绪，可以靠近车辆装载。" % _outing(site_id).place)

func collect(site_id: String, resource: String, amount: int = 1) -> Dictionary:
	if not vehicle_owned(): return _result(false, "这些设备和大宗物资需要主车运输；先探索近郊、修复工程车。")
	if not state.sites.has(site_id):
		return _result(false, "未找到这个回收地点。")
	if amount <= 0:
		return _result(false, "回收数量必须大于零。")
	var site: Dictionary = state.sites[site_id]
	var weight := 0.0
	var unique := ""
	if resource == "unique":
		if site.unique_taken:
			return _result(false, "这里的独特设备已搬走，不会刷新。")
		if not site_prepared(site_id):
			return _result(false, "设备尚未拆卸就绪，请先完成现场拆卸。")
		unique = str(_outing(site_id).unique.id)
		weight = _unique_weight(unique)
	else:
		if not RESOURCES.has(resource):
			return _result(false, "无法回收这种物品。")
		if int(site.remaining[resource]) < amount:
			return _result(false, "这里剩余的%s不足%d。" % [LABELS[resource], amount])
		weight = float(balance.resources[resource].kg) * amount
	if cargo_weight() + weight > cargo_capacity() + 0.0001:
		return _result(false, "货舱超重：需要%.1f kg空位，目前余量%.1f kg。物品仍留在原地。" % [weight, cargo_capacity() - cargo_weight()])
	if resource == "unique":
		site.unique_taken = true
		state.cargo_unique.append(unique)
		if unique == "machine" and not state.upgrades.G2:
			# The scene owns the timed, cancellable loading interaction.
			return _result(true, "机床已通过手动坡板装车；未装G2也能运输。")
		return _result(true, "%s已固定在货舱。" % LABELS[unique])
	site.remaining[resource] -= amount
	state.cargo[resource] += amount
	return _result(true, "已装载%s × %d；总载重%.1f / %.0f kg。" % [LABELS[resource], amount, cargo_weight(), cargo_capacity()])

func unload() -> Dictionary:
	if not vehicle_owned(): return _result(false, "尚未取得主车；随身材料请使用背包存入基地。")
	if not state.at_base:
		return _result(false, "请将车辆开回基地卸货。")
	var plan: Dictionary = state.get("salvage_plan", {})
	var unloading_plan: bool = plan.get("phase", "") == "loaded"
	if unloading_plan:
		var reward: Dictionary = SALVAGE_PLANS[plan.site].reward
		for resource in MATERIALS:
			if int(state.materials[resource]) + int(state.cargo[resource]) + int(reward.get(resource, 0)) > 100000000:
				return _result(false, "基地库存已达上限，回收包与货物保持不变。")
	var receipt := {"materials":{}, "F":float(state.cargo.F), "unique":state.cargo_unique.duplicate()}
	var loose_delivery := false
	for quantity in state.cargo.values(): loose_delivery = loose_delivery or float(quantity) > 0.0
	var count := 0.0
	for resource in MATERIALS:
		receipt.materials[resource] = int(state.cargo[resource])
		count += float(state.cargo[resource])
		state.materials[resource] += int(state.cargo[resource])
		state.cargo[resource] = 0
	count += float(state.cargo.F) + state.cargo_unique.size()
	state.base_fuel += float(state.cargo.F)
	state.cargo.F = 0.0
	for unique in state.cargo_unique:
		if not state.stored_unique.has(unique):
			state.stored_unique.append(unique)
	state.cargo_unique.clear()
	_mark_opening_delivery(loose_delivery)
	if unloading_plan:
		var spec: Dictionary = SALVAGE_PLANS[plan.site]
		for resource in spec.reward:
			state.materials[resource] += int(spec.reward[resource])
			receipt.materials[resource] += int(spec.reward[resource])
			count += int(spec.reward[resource])
		state.salvage_completed = int(state.get("salvage_completed", 0)) + 1
		receipt.salvage = {"id":int(plan.id), "site":str(plan.site), "title":str(spec.title), "reward":spec.reward.duplicate(true), "completed":int(state.salvage_completed)}
		state.salvage_plan = {}
	var result := _result(true, "货物已入库，独特设备可在工作台安装。" if count > 0 else "货舱已经清空。")
	if unloading_plan:
		result = _result(true, "%s已完成，回收材料已入库；可以安排下一次远征。" % receipt.salvage.title)
	result.receipt = receipt
	return result

func refuel(amount: float = 20.0) -> Dictionary:
	if not vehicle_owned(): return _result(false, "尚未取得主车；请去废弃工地完成三项检修。")
	if not is_finite(amount) or amount <= 0:
		return _result(false, "加油数量必须大于零。")
	var source := float(state.base_fuel) if state.at_base else float(state.cargo.F)
	var transfer := minf(amount, minf(source, 80.0 - float(state.fuel)))
	if transfer <= 0.00001:
		return _result(false, "油箱已满。" if state.fuel >= 80.0 else "没有可用燃料；可以步行回基地走近郊回收路线。")
	if state.at_base:
		state.base_fuel -= transfer
	else:
		state.cargo.F -= transfer
	state.fuel += transfer
	return _result(true, "已补充%.1f点燃料，油箱%.1f / 80。" % [transfer, state.fuel])

func refuel_heater() -> Dictionary:
	if not state.at_base:
		return _result(false, "请回基地为住所暖炉补充材料。")
	if not _valid_state(state):
		return _result(false, "当前数据异常，暖炉补给未执行，材料保持不变。")
	var heating: Dictionary = balance.base_heating
	var capacity := float(heating.capacity_minutes)
	if float(state.heater_minutes) >= capacity:
		return _result(false, "暖炉储备已满，无需消耗材料。")
	var cost: Dictionary = heating.refill_cost
	if not _has_cost(cost):
		return _result(false, "暖炉补给需要：%s。材料不足，未扣除库存。" % _cost_text(cost))
	var added := minf(float(heating.refill_minutes), capacity - float(state.heater_minutes))
	_pay(cost)
	state.heater_minutes += added
	return _result(true, "暖炉已补充%.0f分钟供暖，当前储备%.0f / %.0f分钟。" % [added, state.heater_minutes, capacity])

func refuel_portable(amount: float = 20.0) -> Dictionary:
	if not vehicle_owned(): return _result(false, "尚未取得主车，不能使用车辆货舱。")
	if not is_finite(amount) or amount <= 0.0:
		return _result(false, "加油数量必须为大于零的有限数值。")
	if not _valid_state(state):
		return _result(false, "当前数据异常，随车燃料保持不变。")
	var transfer := minf(amount, minf(float(state.cargo.F), 80.0 - float(state.fuel)))
	if transfer <= 0.0:
		return _result(false, "油箱已满。" if state.fuel >= 80.0 else "货舱没有可用的备用燃料。")
	state.cargo.F -= transfer
	state.fuel += transfer
	var result := _result(true, "已从货舱补充%.1f点燃料，油箱%.1f / 80。" % [transfer, state.fuel])
	result.transferred = transfer
	return result

func has_facility(kind: String) -> bool:
	var facilities = state.get("facilities", {})
	return FACILITY_COSTS.has(kind) and facilities is Dictionary and facilities.get(kind) is Dictionary

func can_afford_facility(kind: String) -> bool:
	return FACILITY_COSTS.has(kind) and not has_facility(kind) and _valid_state(state) and _has_cost(FACILITY_COSTS[kind])

func facility_placement_error(kind: String, cell: Vector2i, rotation: int = 0) -> String:
	# Preview query is side-effect-free and deliberately ignores the available budget.
	if not _valid_state(state):
		return "当前设施数据异常，暂时不能放置。"
	return _facility_layout_error(state, kind, cell, rotation, true)

func _facility_layout_error(candidate: Dictionary, kind: String, cell: Vector2i, rotation: int, adding: bool) -> String:
	if not FACILITY_COSTS.has(kind):
		return "未知基地设施。"
	if cell.x < 5 or cell.x > 25 or cell.y < -12 or cell.y > 12:
		return "设施须放在基地建造区内。"
	if rotation < 0 or rotation > 3:
		return "设施方向必须为0至3。"
	var facilities: Dictionary = candidate.get("facilities", {})
	if adding and facilities.has(kind):
		return "%s已经建成，每种只能建造一座。" % FACILITY_LABELS[kind]
	for other_kind in facilities:
		if other_kind == kind:
			continue
		var other: Dictionary = facilities[other_kind]
		if int(other.cell[0]) == cell.x and int(other.cell[1]) == cell.y:
			return "这个位置已有其他设施。"
	for piece in candidate.buildings:
		if piece.kind == "post" and int(piece.cell[0]) == cell.x and int(piece.cell[1]) == cell.y:
			return "立柱占用了设施的放置位置。"
	if candidate.upgrades.workshop:
		var workshop: Array = candidate.get("workshop_position", [-4,0,-5])
		if Vector2(cell.x * 2.0 - float(workshop[0]), cell.y * 2.0 - float(workshop[2])).length() < 2.0:
			return "设施距离精密工坊太近，请留出至少2米。"
	return ""

func build_facility(kind: String, cell: Vector2i, rotation: int = 0) -> Dictionary:
	if not state.at_base:
		return _result(false, "请回基地放置设施。")
	var error := facility_placement_error(kind, cell, rotation)
	if not error.is_empty():
		return _result(false, error)
	var cost: Dictionary = FACILITY_COSTS[kind]
	if not _has_cost(cost):
		return _result(false, "建造%s需要：%s。" % [FACILITY_LABELS[kind], _cost_text(cost)])
	_pay(cost)
	if not state.has("facilities"):
		state.facilities = {}
	state.facilities[kind] = {"cell":[cell.x,cell.y], "rotation":rotation}
	return _result(true, "%s已建成，可走近使用。" % FACILITY_LABELS[kind])

func remove_facility(kind: String) -> Dictionary:
	if not state.at_base:
		return _result(false, "请回基地拆除设施。")
	if not _valid_state(state):
		return _result(false, "当前设施数据异常，未拆除或返还材料。")
	if not has_facility(kind):
		return _result(false, "未找到要拆除的设施。")
	for resource in FACILITY_COSTS[kind]:
		state.materials[resource] += int(FACILITY_COSTS[kind][resource])
	state.facilities.erase(kind)
	return _result(true, "%s已拆除，建造材料全额返还；已消耗的服务物资不返还。" % FACILITY_LABELS[kind])

func pack_fuel(amount: float = 20.0) -> Dictionary:
	if not vehicle_owned(): return _result(false, "尚未取得主车，不能向车辆货舱装桶。")
	if not is_finite(amount) or amount <= 0.0:
		return _result(false, "备用燃料数量必须为大于零的有限数值。")
	if not state.at_base or not has_facility("fuel_rack"):
		return _result(false, "请在基地建好备用燃料架后装桶。")
	if not _valid_state(state):
		return _result(false, "当前数据异常，备用燃料保持不变。")
	var per_kg := float(balance.resources.F.kg)
	var capacity_limit := maxf(0.0, cargo_capacity() - cargo_weight()) / per_kg
	var transfer := minf(amount, minf(float(state.base_fuel), capacity_limit))
	if transfer <= 0.0:
		return _result(false, "基地没有可用燃料。" if state.base_fuel <= 0.0 else "货舱没有剩余载重，备用燃料仍留在基地。")
	state.base_fuel -= transfer
	state.cargo.F += transfer
	var result := _result(true, "已装入%.1f点备用燃料，占重%.2f kg；总载重%.1f / %.0f kg。" % [transfer, transfer * per_kg, cargo_weight(), cargo_capacity()])
	result.transferred = transfer
	return result

func service_vehicle(system: String) -> Dictionary:
	if not vehicle_owned(): return _result(false, "先修复取得主车，再进行车辆保养。")
	var names := {"power":"动力", "mobility":"行走", "electrical":"电气"}
	if not names.has(system):
		return _result(false, "未知车辆系统。")
	if not state.at_base or not has_facility("service_bench"):
		return _result(false, "请在基地建好车辆养护台后进行保养。")
	if not _valid_state(state):
		return _result(false, "当前数据异常，未执行车辆保养。")
	var current := float(state.vehicle[system])
	if current >= 80.0:
		return _result(false, "%s系统已达到80%%，无需基础保养；完整维修可恢复至100%%。" % names[system])
	if not _has_cost({"S":1}) or float(state.base_fuel) < 1.0:
		return _result(false, "保养需要废金属1、基地燃料1；不足时不扣除。")
	state.materials.S -= 1
	state.base_fuel -= 1.0
	state.vehicle[system] = minf(80.0, current + 25.0)
	var result := _result(true, "%s系统已恢复至%.0f%%，消耗废金属1、基地燃料1。" % [names[system], state.vehicle[system]])
	result.restored = float(state.vehicle[system]) - current
	return result

func tick(dt: float, context: Dictionary) -> void:
	if not is_finite(dt) or dt <= 0:
		return
	var minutes := dt / 60.0
	state.elapsed += dt
	state.at_base = bool(context.get("at_base", false))
	var driving: bool = vehicle_owned() and bool(context.get("driving", false))
	var working: bool = vehicle_owned() and bool(context.get("working", false))
	var heated: bool = vehicle_owned() and bool(context.get("heated", false))
	var speed := clampf(float(context.get("speed_ratio", 0.0)), 0.0, 1.0)
	var rate := 0.0
	if driving:
		rate = maxf(0.0, float(context.get("drive_rate", 4.0 + 2.0 * speed)))
		if state.upgrades.G3:
			rate *= 0.85
	elif working:
		rate = 2.0
	elif heated and not state.at_base:
		rate = 1.0
	var powered_minutes := minutes
	if rate > 0.0:
		powered_minutes = minf(minutes, float(state.fuel) / rate)
		state.fuel = maxf(0.0, float(state.fuel) - rate * minutes)
	elif not state.at_base:
		powered_minutes = 0.0
	state.stats.food = maxf(0.0, float(state.stats.food) - 0.5 * minutes)
	state.stats.water = maxf(0.0, float(state.stats.water) - 0.8 * minutes)
	var warm_minutes := 0.0
	var warm_rate := 10.0
	if state.at_base:
		warm_rate = float(balance.base_heating.warmth_gain_per_minute)
		warm_minutes = minf(minutes, float(state.heater_minutes))
		state.heater_minutes = maxf(0.0, float(state.heater_minutes) - minutes)
	else:
		state.stats.energy = maxf(0.0, float(state.stats.energy) - 0.6 * minutes)
		if heated or driving or working:
			warm_minutes = powered_minutes
	state.stats.warmth = minf(100.0, float(state.stats.warmth) + warm_rate * warm_minutes)
	# The base is a windproof shelter even after its independent heater runs dry.
	var sheltered: bool = state.at_base and bool(balance.base_heating.shelter_blocks_cold)
	var cold_minutes := 0.0 if sheltered else minutes - warm_minutes
	var cold_rate := 10.0 if context.get("severe", false) else 4.0
	# Explicit weather/shelter inputs do not add clocks or fields to the save schema.
	# Invalid optional values fall back to legacy exposure; temporary shelter never
	# provides the complete cold immunity reserved for the fixed home base.
	cold_rate = _bounded_context_number(context.get("cold_rate"), cold_rate, 0.0, MAX_EXPOSED_COLD_RATE)
	if not OpeningModel.legacy(state) and not state.progression.homecoming:
		cold_rate = minf(cold_rate, 2.0)
	var shelter_factor := _bounded_context_number(context.get("shelter_factor"), 0.0, 0.0, MAX_SHELTER_REDUCTION)
	cold_rate *= 1.0 - shelter_factor
	var zero_warmth_minutes := maxf(0.0, cold_minutes - float(state.stats.warmth) / cold_rate) if cold_rate > 0.0 else 0.0
	state.stats.warmth = maxf(0.0, float(state.stats.warmth) - cold_rate * cold_minutes)
	state.stats.health = maxf(0.0, float(state.stats.health) - 2.0 * zero_warmth_minutes)
	var damage := clampf(float(context.get("damage", 0.0)), 0.0, 100.0)
	if damage > 0.0:
		apply_damage(damage)

func _bounded_context_number(value: Variant, fallback: float, low: float, high: float) -> float:
	if value is int or value is float:
		var number := float(value)
		if is_finite(number):
			return clampf(number, low, high)
	return fallback

func apply_damage(amount: float) -> Dictionary:
	if not vehicle_owned(): return _result(false, "尚未取得主车。")
	if not is_finite(amount) or amount <= 0.0:
		return _result(false, "没有需要结算的碰撞伤害。")
	var damage := minf(amount, 100.0)
	state.vehicle.mobility = maxf(0.0, float(state.vehicle.mobility) - damage)
	state.vehicle.power = maxf(0.0, float(state.vehicle.power) - damage * 0.5)
	state.vehicle.electrical = maxf(0.0, float(state.vehicle.electrical) - damage * 0.3)
	return _result(true, "碰撞造成车辆损伤，可在车辆面板查看并维修。")

func build_piece_error(kind: String, cell: Vector2i, rotation: int = 0) -> String:
	if not state.at_base:
		return "请回基地进入建造模式。"
	if not PART_COSTS.has(kind):
		return "未知构件。"
	if kind == "post":
		for facility in state.get("facilities", {}).values():
			if int(facility.cell[0]) == cell.x and int(facility.cell[1]) == cell.y:
				return "这个位置已有基地设施，不能放置立柱。"
	var normalized_rotation := posmod(rotation, 4)
	for piece in state.buildings:
		if piece.kind == kind and int(piece.cell[0]) == cell.x and int(piece.cell[1]) == cell.y and int(piece.rotation) == normalized_rotation:
			return "这个位置已经有同方向的同类构件。"
	var cost: Dictionary = PART_COSTS[kind]
	if not _has_cost(cost):
		return "建造需要：%s。" % _cost_text(cost)
	return ""

func build_piece(kind: String, cell: Vector2i, rotation: int = 0) -> Dictionary:
	var error := build_piece_error(kind, cell, rotation)
	if not error.is_empty():
		return _result(false, error)
	_pay(PART_COSTS[kind])
	var id := int(state.next_building_id)
	state.next_building_id = id + 1
	state.buildings.append({"id":id,"kind":kind,"cell":[cell.x, cell.y],"rotation":posmod(rotation, 4),"health":100.0})
	var result := _result(true, "%s已建造。拆除会全额返还材料。" % LABELS[kind])
	result["id"] = id
	return result

func remove_piece(id: int) -> Dictionary:
	if not state.at_base:
		return _result(false, "请回基地拆除构件。")
	for index in state.buildings.size():
		var piece: Dictionary = state.buildings[index]
		if int(piece.id) == id:
			for resource in PART_COSTS[piece.kind]:
				state.materials[resource] += int(PART_COSTS[piece.kind][resource])
			state.buildings.remove_at(index)
			return _result(true, "构件已拆除，投入材料全部返还。")
	return _result(false, "未找到要拆除的构件。")

func repair_cost() -> Dictionary:
	var total := {"S":0,"P":0}
	for piece in state.buildings:
		if float(piece.health) >= 100.0:
			continue
		var original: Dictionary = PART_COSTS[piece.kind]
		total.P += mini(int(ceil((100.0 - float(piece.health)) / 25.0)), int(original.get("P", 0)))
		total.S += mini(1, int(original.get("S", 0)))
	return total

func repair_all() -> Dictionary:
	if not state.at_base:
		return _result(false, "请回基地维护台批量修理。")
	var cost := repair_cost()
	if not _has_cost(cost):
		return _result(false, "批量维修需要：%s。" % _cost_text(cost))
	_pay(cost)
	var repaired := 0
	for piece in state.buildings:
		if piece.health < 100.0:
			repaired += 1
			piece.health = 100.0
	return _result(true, "已修复%d个构件，消耗%s。" % [repaired, _cost_text(cost)] if repaired > 0 else "所有构件完好，无需维修。")

func emergency_repair() -> Dictionary:
	if not vehicle_owned(): return _result(false, "故障工程车需要专用组件，不能用应急维修跳过检修。")
	if state.repair_kits <= 0:
		return _result(false, "没有修理包。初始工作台可用废金属2、机械件1制作。")
	var weakest := "power"
	for system in ["mobility", "electrical"]:
		if float(state.vehicle[system]) < float(state.vehicle[weakest]):
			weakest = system
	var health := float(state.vehicle[weakest])
	if health >= 60.0:
		return _result(false, "车辆系统均达到60%，无需使用应急修理包。")
	state.vehicle[weakest] = 40.0 if health < 40.0 else 60.0
	state.repair_kits -= 1
	return _result(true, "应急修理完成，最弱系统恢复到%.0f%%。" % state.vehicle[weakest])

func repair_vehicle() -> Dictionary:
	if not vehicle_owned(): return _result(false, "故障工程车需要在废弃工地现场检修。")
	if not state.at_base:
		return _result(false, "完整维修需要返回基地工作台。")
	var damaged := false
	for value in state.vehicle.values():
		if float(value) < 100.0:
			damaged = true
	if not damaged:
		return _result(true, "车辆三类系统均完好，无需维修。")
	if not _has_cost(VEHICLE_REPAIR_COST):
		return _result(false, "车辆维修需要废金属2、机械件1、电气件1。")
	_pay(VEHICLE_REPAIR_COST)
	for system in state.vehicle:
		state.vehicle[system] = 100.0
	return _result(true, "动力、行走、电气已修复，无需精密工坊。")

func eat() -> Dictionary:
	if state.food_bundles <= 0:
		return _result(false, "没有食物饮水套装，可通过近郊回收补给。")
	if state.stats.food >= 100.0 and state.stats.water >= 100.0:
		return _result(false, "目前不需要补充食物和饮水。")
	state.food_bundles -= 1
	state.stats.food = minf(100.0, float(state.stats.food) + 30.0)
	state.stats.water = minf(100.0, float(state.stats.water) + 30.0)
	return _result(true, "已使用一份补给，食物与水分各恢复30。")

func rest() -> Dictionary:
	if not state.at_base:
		return _result(false, "请回到基地住所休息。")
	if not _valid_state(state):
		return _result(false, "当前数据异常，未开始休息，时间与物资保持不变。")
	tick(300.0, {"at_base":true})
	state.stats.energy = minf(100.0, float(state.stats.energy) + 40.0)
	state.stats.health = minf(100.0, float(state.stats.health) + 20.0)
	return _result(true, "已在住所休息5分钟，恢复精力40、生命20。")

func recovery_run() -> Dictionary:
	if not OpeningModel.legacy(state):
		return _result(false, "新旅程请步行去近郊补给棚，把物资放入背包后回基地存放。")
	if not state.at_base:
		return _result(false, "先步行返回基地，再出发走近郊回收路线；不需要车辆。")
	if not state.get("recovery_pending", false):
		return _result(false, "先步行到近郊回收点收集物资，再返回基地结算。")
	for resource in MATERIALS:
		state.materials[resource] += int(balance.recovery_route.reward[resource])
	state.base_fuel += float(balance.recovery_route.reward.F)
	if OpeningModel.legacy(state) or int(state.food_bundles) < 6: state.food_bundles += 1
	state.recovery_count += 1
	state.recovery_pending = false
	state.at_base = true
	return _result(true, "近郊回收已入库：废金属4、机械件1、电气件1、建材2、燃料12、补给1。")

func _number(value: Variant, low: float, high: float, integer: bool = false) -> bool:
	if not (value is int or value is float):
		return false
	var number := float(value)
	return is_finite(number) and number >= low and number <= high and (not integer or number == floor(number))

func _valid_vector(value: Variant) -> bool:
	if not value is Array or value.size() != 3:
		return false
	for coordinate in value:
		if not _number(coordinate, -100000, 100000):
			return false
	return true

func _valid_state(candidate: Variant) -> bool:
	if not candidate is Dictionary:
		return false
	for section in ["materials","cargo","upgrades","sites","stats","vehicle"]:
		if not candidate.get(section) is Dictionary:
			return false
	for resource in MATERIALS:
		if not _number(candidate.materials.get(resource), 0, 100000000, true):
			return false
	for resource in RESOURCES:
		if not _number(candidate.cargo.get(resource), 0, 100000000, resource != "F"):
			return false
	for key in UPGRADE_KEYS:
		if not candidate.upgrades.get(key) is bool:
			return false
	if candidate.upgrades.G3 and not candidate.upgrades.workshop:
		return false
	for key in ["health","warmth","food","water","energy"]:
		if not _number(candidate.stats.get(key), 0, 100):
			return false
	for key in ["power","mobility","electrical"]:
		if not _number(candidate.vehicle.get(key), 0, 100):
			return false
	for key in ["base_fuel","elapsed"]:
		if not _number(candidate.get(key), 0, 1000000000):
			return false
	if not _number(candidate.get("fuel"), 0, 80) or not _number(candidate.get("heater_minutes"), 0, float(balance.base_heating.capacity_minutes)):
		return false
	for key in ["repair_kits","food_bundles","recovery_count"]:
		if not _number(candidate.get(key), 0, 100000000, true):
			return false
	# A newly placed building receives this ID before the counter increments.
	# Accepting zero on an empty save would create an invalid, unsaveable first piece.
	if not _number(candidate.get("next_building_id"), 1, 100000000, true):
		return false
	if not candidate.get("at_base") is bool or not candidate.get("complete") is bool:
		return false
	if not candidate.get("recovery_pending", false) is bool:
		return false
	if not candidate.get("winch_cleared", false) is bool:
		return false
	if candidate.complete != bool(candidate.upgrades.workshop and candidate.upgrades.G3):
		return false
	var owned: Array = []
	for key in ["cargo_unique","stored_unique"]:
		if not candidate.get(key) is Array:
			return false
		for unique in candidate[key]:
			if not unique is String or not UNIQUE_IDS.has(unique) or owned.has(unique):
				return false
			owned.append(unique)
	if candidate.has("recovery_cache"):
		var cache = candidate.recovery_cache
		if not cache is Dictionary or not cache.get("cargo") is Dictionary or not cache.get("unique") is Array or not _valid_vector(cache.get("position")):
			return false
		for resource in RESOURCES:
			if not _number(cache.cargo.get(resource), 0, 100000000, resource != "F"):
				return false
		for unique in cache.unique:
			if not unique is String or not UNIQUE_IDS.has(unique) or owned.has(unique):
				return false
			owned.append(unique)
	if candidate.has("session"):
		var session = candidate.session
		if not session is Dictionary:
			return false
		for key in ["player", "truck"]:
			if not _valid_vector(session.get(key)):
				return false
		for key in ["truck_yaw", "yaw", "pitch"]:
			if not _number(session.get(key), -100000, 100000):
				return false
		for key in ["driving", "deployed"]:
			if not session.get(key) is bool:
				return false
		if session.has("caravan_occupant"):
			var occupant = session.caravan_occupant
			if not occupant is Dictionary or occupant.size() != 2 or session.driving:
				return false
			if not _number(occupant.get("id"), 1, CaravanModel.MAX_ID, true):
				return false
			var caravan = candidate.get("caravan", CaravanModel.empty_state())
			if not CaravanModel.valid(caravan):
				return false
			var car: Dictionary = CaravanModel.get_car(caravan, int(occupant.id))
			if car.is_empty() or not _number(occupant.get("floor"), 0, int(car.floors) - 1, true):
				return false
		if session.has("caravan_poses"):
			var poses = session.caravan_poses
			var caravan = candidate.get("caravan", CaravanModel.empty_state())
			if not CaravanModel.valid(caravan) or not poses is Array or poses.size() != caravan.cars.size():
				return false
			var pose_ids: Array[int] = []
			for pose in poses:
				if not pose is Dictionary or pose.size() != 3 or not _number(pose.get("id"), 1, CaravanModel.MAX_ID, true):
					return false
				var id := int(pose.id)
				if pose_ids.has(id) or CaravanModel.get_car(caravan, id).is_empty():
					return false
				if not _valid_vector(pose.get("position")) or not _number(pose.get("yaw"), -100000, 100000):
					return false
				pose_ids.append(id)
		if session.has("settings"):
			var options = session.settings
			if not options is Dictionary:
				return false
			if not _number(options.get("sensitivity", 1.0), 0.5, 1.5):
				return false
			for key in ["vsync", "antialiasing"]:
				if not options.get(key, true) is bool:
					return false
	if candidate.has("workshop_position") and not _valid_vector(candidate.workshop_position):
		return false
	for recipe in ["G1","G2","workshop"]:
		if candidate.upgrades[recipe]:
			var unique: String = balance.recipes[recipe].unique
			if owned.has(unique):
				return false
			owned.append(unique)
	for outing in balance.outings:
		var site = candidate.sites.get(outing.id)
		if not site is Dictionary or not site.get("remaining") is Dictionary or not site.get("unique_taken") is bool:
			return false
		if site.has("prepared") and (not site.prepared is bool or (site.unique_taken and not site.prepared)):
			return false
		if site.unique_taken != owned.has(outing.unique.id):
			return false
		for resource in RESOURCES:
			if not _number(site.remaining.get(resource), 0, float(outing.reward[resource]), true):
				return false
	if not _valid_salvage_state(candidate):
		return false
	if not CaravanModel.valid(candidate.get("caravan", CaravanModel.empty_state())):
		return false
	var weight := 3.0
	for resource in RESOURCES:
		weight += float(candidate.cargo[resource]) * float(balance.resources[resource].kg)
	for unique in candidate.cargo_unique:
		weight += _unique_weight(unique)
	var plan: Dictionary = candidate.get("salvage_plan", {})
	if plan.get("phase", "") == "loaded":
		weight += _salvage_weight(str(plan.site))
	if weight > (160.0 if candidate.upgrades.G2 else 120.0) + CaravanModel.capacity_bonus(candidate.get("caravan", CaravanModel.empty_state())) + 0.0001:
		return false
	if not candidate.get("buildings") is Array or candidate.buildings.size() > 10000:
		return false
	var ids: Array = []
	var positions: Array = []
	for piece in candidate.buildings:
		if not piece is Dictionary or not PART_COSTS.has(piece.get("kind", "")):
			return false
		if not _number(piece.get("id"), 1, 100000000, true) or ids.has(piece.id):
			return false
		if not piece.get("cell") is Array or piece.cell.size() != 2:
			return false
		if not _number(piece.cell[0], -100000, 100000, true) or not _number(piece.cell[1], -100000, 100000, true):
			return false
		if not _number(piece.get("rotation"), 0, 3, true) or not _number(piece.get("health"), 0, 100):
			return false
		var pos_key := "%s:%d:%d:%d" % [piece.kind, piece.cell[0], piece.cell[1], piece.rotation]
		if positions.has(pos_key) or int(candidate.next_building_id) <= int(piece.id):
			return false
		ids.append(piece.id)
		positions.append(pos_key)
	return _valid_facilities(candidate) and OpeningModel.valid(candidate, balance.resources)

func _valid_salvage_state(candidate: Dictionary) -> bool:
	# Only absent fields are legacy defaults. Explicit nulls, fractional counters,
	# invented sites/rewards and unbacked cached packages must never be repaired.
	var plan = candidate.get("salvage_plan", {})
	var completed = candidate.get("salvage_completed", 0)
	var next_id = candidate.get("next_salvage_id", 1)
	if not plan is Dictionary or not _number(completed, 0, MAX_SALVAGE_COUNTER - 1, true) or not _number(next_id, 1, MAX_SALVAGE_COUNTER, true):
		return false
	if int(completed) >= int(next_id):
		return false
	if plan.is_empty():
		return true
	if plan.size() != 3 or not _number(plan.get("id"), 1, MAX_SALVAGE_COUNTER - 1, true):
		return false
	if int(plan.id) >= int(next_id) or int(completed) >= int(plan.id):
		return false
	if not plan.get("site") is String or not SALVAGE_PLANS.has(plan.site):
		return false
	if not plan.get("phase") is String or not ["assigned", "loaded", "cached"].has(plan.phase):
		return false
	if not bool(candidate.sites[plan.site].unique_taken):
		return false
	if plan.phase == "cached" and not candidate.has("recovery_cache"):
		return false
	return true

func _valid_facilities(candidate: Dictionary) -> bool:
	if not candidate.has("facilities"):
		return true
	if not candidate.facilities is Dictionary:
		return false
	for kind in candidate.facilities:
		if not FACILITY_COSTS.has(kind):
			return false
		var facility = candidate.facilities[kind]
		if not facility is Dictionary or not facility.get("cell") is Array or facility.cell.size() != 2:
			return false
		if not _number(facility.cell[0], 5, 25, true) or not _number(facility.cell[1], -12, 12, true) or not _number(facility.get("rotation"), 0, 3, true):
			return false
	for kind in candidate.facilities:
		var facility: Dictionary = candidate.facilities[kind]
		var cell := Vector2i(int(facility.cell[0]), int(facility.cell[1]))
		if not _facility_layout_error(candidate, kind, cell, int(facility.rotation), false).is_empty():
			return false
	return true

func _read_save(path: String) -> Variant:
	if not FileAccess.file_exists(path):
		return null
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null or file.get_length() > 8388608:
		return null
	var parser := JSON.new()
	if parser.parse(file.get_as_text()) != OK:
		return null
	var envelope = parser.data
	if not envelope is Dictionary or envelope.get("schema_version") != SCHEMA_VERSION:
		return null
	var candidate = envelope.get("state")
	if not _valid_state(candidate):
		return null
	# Schema 1 saves from before on-site dismantling remain compatible. Validate
	# explicit values first; only absent fields may receive the legacy default.
	for outing in balance.outings:
		var site: Dictionary = candidate.sites[outing.id]
		if not site.has("prepared"):
			site.prepared = site.unique_taken
	if not candidate.has("facilities"):
		candidate.facilities = {}
	if not candidate.has("salvage_plan"):
		candidate.salvage_plan = {}
	if not candidate.has("salvage_completed"):
		candidate.salvage_completed = 0
	if not candidate.has("next_salvage_id"):
		candidate.next_salvage_id = 1
	if not candidate.has("caravan"):
		candidate.caravan = CaravanModel.empty_state()
	if not candidate.has("progression"):
		candidate.progression = OpeningModel.initial(true)
		candidate.backpack = OpeningModel.empty_pack()
		var had_caravan := bool(candidate.caravan.starter_claimed)
		candidate.progression.trailer_released = had_caravan
		candidate.progression.trailer_recovered = had_caravan
		candidate.progression.trailer_home = had_caravan
	return candidate

func save_game(path: String) -> bool:
	if path.is_empty() or not _valid_state(state):
		_result(false, "保存失败：当前数据无效，原存档保持不变。")
		return false
	var full_path := ProjectSettings.globalize_path(path)
	if DirAccess.make_dir_recursive_absolute(full_path.get_base_dir()) != OK:
		_result(false, "无法创建存档目录，原存档保持不变。")
		return false
	var temp_path := full_path + ".tmp"
	var file := FileAccess.open(temp_path, FileAccess.WRITE)
	if file == null:
		_result(false, "无法写入临时存档，原存档保持不变。")
		return false
	file.store_string(JSON.stringify({"schema_version":SCHEMA_VERSION,"state":state}))
	file.flush()
	var write_error := file.get_error()
	file.close()
	if write_error != OK or _read_save(temp_path) == null:
		_result(false, "存档校验失败，原存档保持不变。")
		return false
	var rollback_path := full_path + ".swap"
	# A process interruption between the two renames leaves the last good save here.
	# Restore it first so a subsequent write failure still preserves that progress.
	if not FileAccess.file_exists(full_path) and _read_save(rollback_path) != null:
		if DirAccess.rename_absolute(rollback_path, full_path) != OK:
			_result(false, "无法恢复中断保存的旧文件，进度文件保持不变。")
			return false
	var had_original := FileAccess.file_exists(full_path)
	var valid_original: bool = _read_save(full_path) != null
	if FileAccess.file_exists(rollback_path):
		DirAccess.remove_absolute(rollback_path)
	if had_original and DirAccess.rename_absolute(full_path, rollback_path) != OK:
		_result(false, "无法替换存档，原存档保持不变。")
		return false
	if DirAccess.rename_absolute(temp_path, full_path) != OK:
		if had_original:
			DirAccess.rename_absolute(rollback_path, full_path)
		_result(false, "保存失败，已恢复旧存档。")
		return false
	if had_original:
		if valid_original:
			if FileAccess.file_exists(full_path + ".bak"):
				DirAccess.remove_absolute(full_path + ".bak")
			DirAccess.rename_absolute(rollback_path, full_path + ".bak")
		else:
			DirAccess.remove_absolute(rollback_path)
	_result(true, "探索进度已保存。")
	return true

func load_game(path: String) -> bool:
	var candidate = _read_save(path)
	var used_backup := false
	if candidate == null:
		candidate = _read_save(path + ".bak")
		used_backup = candidate != null
	if candidate == null:
		candidate = _read_save(path + ".swap")
		used_backup = candidate != null
	if candidate == null:
		_result(false, "没有有效存档；当前进度保持不变。")
		return false
	state = candidate.duplicate(true)
	if not state.has("recovery_pending"):
		state.recovery_pending = false
	_result(true, "主存档损坏，已读取上一次有效备份。" if used_backup else "已继续上次探索，搜过的地点不会重复发奖。")
	return true
