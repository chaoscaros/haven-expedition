extends RefCounted
## Stable carriage IDs and local floor/slot placement, independent of world poses.
## Limits are prototype capacity budgets, not a one-trailer gameplay rule.

const MAX_CARS := 8
const MAX_FLOORS := 3
const MAX_ID := 100000000
const CAR_COST := {"S":8, "M":2, "P":6}
const FLOOR_COST := {"S":6, "M":1, "P":8}
const FURNITURE := {
	"bed":{"label":"折叠床", "cost":{"P":2}, "exterior":false, "capacity":0},
	"locker":{"label":"储物柜", "cost":{"S":2,"M":1}, "exterior":false, "capacity":20},
	"desk":{"label":"旅行书桌", "cost":{"S":1,"P":2}, "exterior":false, "capacity":0},
	"lamp":{"label":"舱内灯", "cost":{"S":1,"E":1}, "exterior":false, "capacity":0},
	"awning":{"label":"折叠遮棚", "cost":{"S":2,"P":2}, "exterior":true, "capacity":0},
	"rack":{"label":"外挂货架", "cost":{"S":3,"M":1}, "exterior":true, "capacity":15}
}
const RESOURCE_LABELS := {"S":"废金属", "M":"机械件", "E":"电气件", "P":"建材包"}

static func empty_state() -> Dictionary:
	return {"cars":[], "next_id":1, "starter_claimed":false}

static func get_car(caravan: Dictionary, id: int) -> Dictionary:
	for car in caravan.get("cars", []):
		if int(car.id) == id:
			return car
	return {}

static func attached_cars(caravan: Dictionary) -> Array:
	var result: Array = []
	for car in caravan.get("cars", []):
		if car.attached:
			result.append(car)
	return result

static func capacity_bonus(caravan: Dictionary) -> float:
	var capacity := 0.0
	for car in attached_cars(caravan):
		for item in car.furniture:
			capacity += float(FURNITURE[item.kind].capacity)
	return capacity

static func furniture_at(car: Dictionary, floor_index: int, slot: int) -> Dictionary:
	for item in car.get("furniture", []):
		if int(item.floor) == floor_index and int(item.slot) == slot:
			return item
	return {}

static func has_furniture(car: Dictionary, kind: String) -> bool:
	for item in car.get("furniture", []):
		if item.kind == kind:
			return true
	return false

static func cost_text(cost: Dictionary) -> String:
	var parts: Array[String] = []
	for resource in RESOURCE_LABELS:
		if int(cost.get(resource, 0)) > 0:
			parts.append("%s%d" % [RESOURCE_LABELS[resource], int(cost[resource])])
	return "、".join(parts)

static func _integer(value: Variant, minimum: int, maximum: int) -> bool:
	if not (value is int or value is float):
		return false
	var number := float(value)
	return is_finite(number) and number == floor(number) and number >= minimum and number <= maximum

static func valid(value: Variant) -> bool:
	if not value is Dictionary or value.size() != 3:
		return false
	if not value.get("cars") is Array or value.cars.size() > MAX_CARS:
		return false
	if not value.get("starter_claimed") is bool or not _integer(value.get("next_id"), 1, MAX_ID):
		return false
	# No removal/destruction is implemented: IDs stay contiguous and are never reused.
	if int(value.next_id) != value.cars.size() + 1 or value.starter_claimed != (not value.cars.is_empty()):
		return false
	var ids: Array = []
	for car in value.cars:
		if not car is Dictionary or car.size() != 5:
			return false
		if not _integer(car.get("id"), 1, int(value.next_id) - 1) or ids.has(int(car.id)):
			return false
		if not _integer(car.get("floors"), 1, MAX_FLOORS) or not car.get("attached") is bool or not car.get("deployed") is bool:
			return false
		if not car.get("furniture") is Array or car.furniture.size() > int(car.floors) * 6 + 2:
			return false
		var slots: Array[String] = []
		for item in car.furniture:
			if not item is Dictionary or item.size() != 3 or not item.get("kind") is String or not FURNITURE.has(item.kind):
				return false
			if not _integer(item.get("floor"), -1, int(car.floors) - 1):
				return false
			var outside: bool = int(item.floor) == -1
			if outside != bool(FURNITURE[item.kind].exterior) or not _integer(item.get("slot"), 0, 1 if outside else 5):
				return false
			var key := "%d:%d" % [int(item.floor), int(item.slot)]
			if slots.has(key):
				return false
			slots.append(key)
		ids.append(int(car.id))
	return true

static func _result(ok: bool, message: String) -> Dictionary:
	return {"ok":ok, "message":message}

static func _pay(state: Dictionary, cost: Dictionary) -> bool:
	for resource in cost:
		if int(state.materials.get(resource, 0)) < int(cost[resource]):
			return false
	for resource in cost:
		state.materials[resource] -= int(cost[resource])
	return true

static func _placement_error(car: Dictionary, floor_index: Variant, slot: Variant, kind: Variant) -> String:
	if not kind is String or not FURNITURE.has(kind):
		return "没有这种布置物。"
	if not _integer(floor_index, -1, int(car.floors) - 1):
		return "该楼层尚未建造。"
	var outside: bool = int(floor_index) == -1
	if outside != bool(FURNITURE[kind].exterior):
		return "请将家具放在舱内，外挂设备放在车厢外侧。"
	if not _integer(slot, 0, 1 if outside else 5):
		return "该安装位置不存在。"
	if not furniture_at(car, int(floor_index), int(slot)).is_empty():
		return "该位置已有布置物，请先移动或拆下。"
	return ""

static func apply(state: Dictionary, command: String, payload: Dictionary, current_weight: float, base_capacity: float) -> Dictionary:
	# Transactional wrapper: failures never partially charge, reorder or remove.
	var candidate: Dictionary = state.duplicate(true)
	if not candidate.has("caravan"):
		candidate.caravan = empty_state()
	if not valid(candidate.caravan):
		return _result(false, "车组数据异常，本次操作未改变物资和布置。")
	var result := _apply(candidate, command, payload)
	if not result.ok:
		return result
	if current_weight > base_capacity + capacity_bonus(candidate.caravan) + 0.0001:
		return _result(false, "操作后货仓容量不足，请先回基地卸货；车厢、布置与货物保持原样。")
	if not valid(candidate.caravan):
		return _result(false, "车组修改校验失败，本次操作未改变物资和布置。")
	state.caravan = candidate.caravan
	state.materials = candidate.materials
	return result

static func _apply(state: Dictionary, command: String, payload: Dictionary) -> Dictionary:
	var caravan: Dictionary = state.caravan
	var progression: Dictionary = state.get("progression", {})
	if not progression.get("vehicle_owned", true):
		return _result(false, "先修复取得主车，再回收车厢。")
	if not progression.get("legacy", true):
		if command == "claim": return _result(false, "首节车厢需要去维修站B现场回收，基地不提供免费车厢。")
		if not progression.get("trailer_home", false): return _result(false, "先将首节车厢拖回基地，再改装和收展。")
		if command in ["add", "floor"] and not state.upgrades.workshop: return _result(false, "先建立精密工坊，再制造车厢或加建楼层。")
	if command != "deploy" and not bool(state.at_base):
		return _result(false, "车厢改装与编组需要回到基地；野外可以使用现有布置和收展。")
	if command in ["claim", "add"]:
		if command == "claim" and caravan.starter_claimed:
			return _result(false, "基地的旧车厢已经领过，后续车厢需要材料制造。")
		if command == "add" and not caravan.starter_claimed:
			return _result(false, "先领取基地免费提供的旧车厢。")
		if caravan.cars.size() >= MAX_CARS:
			return _result(false, "当前原型最多保存8节车厢，每节最多3层。")
		if command == "add" and not _pay(state, CAR_COST):
			return _result(false, "制造车厢需要：%s。" % cost_text(CAR_COST))
		var id := int(caravan.next_id)
		caravan.cars.append({"id":id,"floors":1,"attached":true,"deployed":false,"furniture":[]})
		caravan.next_id = id + 1
		caravan.starter_claimed = true
		return {"ok":true,"message":"%d号车厢已接到车尾，原有车厢布置保持不变。" % id,"id":id}
	if not _integer(payload.get("id"), 1, MAX_ID):
		return _result(false, "请选择有效车厢。")
	var car := get_car(caravan, int(payload.id))
	if car.is_empty():
		return _result(false, "这节车厢不存在。")
	match command:
		"floor":
			if int(car.floors) >= MAX_FLOORS:
				return _result(false, "这节车厢已达到本版3层上限，仍可追加其他车厢。")
			if not _pay(state, FLOOR_COST):
				return _result(false, "增加一层需要：%s。" % cost_text(FLOOR_COST))
			car.floors = int(car.floors) + 1
			return _result(true, "%d号车厢已增加至%d层；原楼层和布置全部保留。" % [int(car.id), int(car.floors)])
		"attach", "detach":
			var attach := command == "attach"
			if car.attached == attach:
				return _result(false, "车厢已经连接。" if attach else "车厢已经停放在基地。")
			car.attached = attach
			car.deployed = false
			if attach:
				caravan.cars.erase(car)
				caravan.cars.append(car)
			return _result(true, "车厢已接到车尾，布置完整保留。" if attach else "车厢已留在基地，布置完整保留。")
		"forward", "backward":
			if not car.attached:
				return _result(false, "先将这节车厢接入车组，再调整前后顺序。")
			var train := attached_cars(caravan)
			var old_index := train.find(car)
			var next_index := old_index + (-1 if command == "forward" else 1)
			if next_index < 0 or next_index >= train.size():
				return _result(false, "这节车厢已经位于队首。" if command == "forward" else "这节车厢已经位于队尾。")
			var old_global: int = caravan.cars.find(car)
			var next_global: int = caravan.cars.find(train[next_index])
			caravan.cars[old_global] = train[next_index]
			caravan.cars[next_global] = car
			return _result(true, "车厢顺序已调整，家具仍跟随所属车厢。")
		"place":
			var error := _placement_error(car, payload.get("floor"), payload.get("slot"), payload.get("kind"))
			if not error.is_empty():
				return _result(false, error)
			var spec: Dictionary = FURNITURE[payload.kind]
			if not _pay(state, spec.cost):
				return _result(false, "安装%s需要：%s。" % [spec.label, cost_text(spec.cost)])
			car.furniture.append({"floor":int(payload.floor),"slot":int(payload.slot),"kind":str(payload.kind)})
			return _result(true, "%s已固定在所选位置，收展会随舱体一起移动。" % spec.label)
		"remove", "move":
			if not _integer(payload.get("floor"), -1, int(car.floors) - 1) or not _integer(payload.get("slot"), 0, 5):
				return _result(false, "请选择有效的布置位置。")
			var item := furniture_at(car, int(payload.floor), int(payload.slot))
			if item.is_empty():
				return _result(false, "这里没有可以移动或拆下的布置物。")
			if command == "move":
				var error := _placement_error(car, payload.get("to_floor"), payload.get("to_slot"), item.kind)
				if not error.is_empty():
					return _result(false, error)
				item.floor = int(payload.to_floor)
				item.slot = int(payload.to_slot)
				return _result(true, "布置物已移动，没有再次消耗材料。")
			var spec: Dictionary = FURNITURE[item.kind]
			for resource in spec.cost:
				if int(state.materials[resource]) + int(spec.cost[resource]) > 100000000:
					return _result(false, "基地材料已满，暂时不能拆卸返还。")
			for resource in spec.cost:
				state.materials[resource] += int(spec.cost[resource])
			car.furniture.erase(item)
			return _result(true, "%s已拆下，材料全额退回基地。" % spec.label)
		"deploy":
			if not payload.get("value") is bool:
				return _result(false, "请选择展开或收起。")
			if not car.attached and not bool(state.at_base):
				return _result(false, "这节车厢停放在基地，请返回后操作。")
			car.deployed = payload.value
			return _result(true, "车厢已展开，原有楼层与布置保留。" if car.deployed else "车厢已收起，家具保持固定，无需重新摆放。")
	return _result(false, "未知车厢操作。")
