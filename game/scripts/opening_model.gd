extends RefCounted
## Opening milestones are persistent; scene proximity belongs to main.gd.

const PARTS := ["power", "fuel_line", "starter"]
const PART_NAMES := {"power":"电源组件", "fuel_line":"供油组件", "starter":"启动油罐"}
const PART_WEIGHT := {"power":3.0, "fuel_line":2.0, "starter":3.0}
const START_FUEL := 12.0
const SUPPLY := {"S":2, "M":1, "E":1, "P":1, "F":4.0}
const BULK := {"S":8, "M":2, "E":1, "P":8, "F":12.0}

static func empty_pack() -> Dictionary:
	return {"S":0, "M":0, "E":0, "P":0, "F":0.0}

static func initial(legacy: bool = false) -> Dictionary:
	return {"version":1, "legacy":legacy, "vehicle_owned":legacy, "discovered":legacy,
		"homecoming":legacy, "tools":legacy, "parts":{"power":false,"fuel_line":false,"starter":false},
		"installed":{"power":legacy,"fuel_line":legacy,"starter":legacy}, "supply_collected":false,
		"bulk_collected":legacy, "bulk_delivered":legacy, "trailer_released":false, "trailer_recovered":false,
		"trailer_home":false, "weather_origin":0.0}

static func owned(state: Dictionary) -> bool:
	return bool(state.get("progression", {}).get("vehicle_owned", true))

static func legacy(state: Dictionary) -> bool:
	return bool(state.get("progression", {}).get("legacy", true))

static func backpack_weight(state: Dictionary, resources: Dictionary) -> float:
	var weight := 1.0 + float(state.get("food_bundles", 0)) * 0.5 + float(state.get("repair_kits", 0)) * 0.5
	var progression: Dictionary = state.get("progression", initial(true))
	if progression.tools: weight += 1.0
	for part in PARTS:
		if progression.parts[part]: weight += float(PART_WEIGHT[part])
	for resource in state.get("backpack", {}):
		weight += float(state.backpack[resource]) * float(resources[resource].kg)
	return weight

static func valid(state: Dictionary, resources: Dictionary) -> bool:
	# Missing whole extension is the only legacy case; malformed new fields fail.
	if not state.has("progression"):
		return not state.has("backpack")
	var p = state.progression
	if not p is Dictionary or p.size() != initial().size() or p.get("version") != 1:
		return false
	for key in ["legacy","vehicle_owned","discovered","homecoming","tools","supply_collected","bulk_collected","bulk_delivered","trailer_released","trailer_recovered","trailer_home"]:
		if not p.get(key) is bool: return false
	for section in ["parts", "installed"]:
		if not p.get(section) is Dictionary or p[section].size() != 3: return false
		for part in PARTS:
			if not p[section].get(part) is bool: return false
	for part in PARTS:
		if p.parts[part] and p.installed[part]: return false
	if not _number(p.get("weather_origin"), 0.0, float(state.elapsed)): return false
	if not state.get("backpack") is Dictionary or state.backpack.size() != 5: return false
	for resource in empty_pack():
		if not _number(state.backpack.get(resource), 0.0, 100000000.0): return false
		if resource != "F" and float(state.backpack[resource]) != floor(float(state.backpack[resource])): return false
	if not p.legacy:
		if backpack_weight(state, resources) > 20.0001: return false
		if p.homecoming and not p.vehicle_owned: return false
		if p.bulk_collected and not p.homecoming: return false
		if p.bulk_delivered and not p.bulk_collected: return false
		if p.vehicle_owned and (not p.discovered or not p.tools): return false
		for part in PARTS:
			if p.installed[part] and (not p.discovered or not p.tools): return false
			if p.vehicle_owned and not p.installed[part]: return false
			if p.parts[part] and not p.tools: return false
		if p.trailer_recovered and (not p.trailer_released or not p.vehicle_owned or not state.upgrades.G1): return false
		if p.trailer_home and not p.trailer_recovered: return false
		if p.trailer_recovered != bool(state.get("caravan", {}).get("starter_claimed", false)): return false
		if not p.vehicle_owned:
			if float(state.fuel) != 0.0 or not state.cargo_unique.is_empty(): return false
			for quantity in state.cargo.values():
				if float(quantity) != 0.0: return false
			for upgrade in state.upgrades.values():
				if upgrade: return false
			if state.get("session", {}).get("driving", false) or state.get("session", {}).get("deployed", false): return false
	return true

static func _number(value: Variant, low: float, high: float) -> bool:
	return (value is int or value is float) and is_finite(float(value)) and float(value) >= low and float(value) <= high

static func objective(state: Dictionary) -> Dictionary:
	if legacy(state): return {}
	var p: Dictionary = state.progression
	if not p.tools:
		return {"target":"tools", "message":"先在养护站落脚；步行到林场棚取手工具，沿途补给可带回住所。"}
	if not p.vehicle_owned:
		if not p.discovered: return {"target":"truck", "message":"手工具已找到：步行到废弃工地检查故障工程车。"}
		for part in PARTS:
			if not p.installed[part] and not p.parts[part]:
				return {"target":part, "message":"修复工程车：寻找%s；其余部件可以顺路一起带走。" % PART_NAMES[part]}
		return {"target":"truck", "message":"部件已齐：回到故障车旁统一检修，安装三项后启动。"}
	if not p.homecoming: return {"target":"base", "message":"工程车已修好：驾驶回养护站，开启第一次车辆运输。"}
	if p.trailer_recovered and not p.trailer_home:
		return {"target":"base", "message":"首节空车厢已挂接：亲手拖回基地，即可布置和侧展。"}
	if p.bulk_collected and not p.bulk_delivered:
		for quantity in state.get("recovery_cache", {}).get("cargo", {}).values():
			if float(quantity) > 0.0:
				return {"target":"cache", "message":"首趟货物留在遗留物资处：开车取回，再回基地卸货。"}
		return {"target":"base", "message":"首批近郊物资已装走：回到基地卸下货舱，转入背包的材料可在住所存放。"}
	if not p.bulk_collected: return {"target":"bulk", "message":"驾驶到近郊建材堆，装运徒步时带不走的大宗物资，再回基地卸货。"}
	if state.upgrades.G1 and not p.trailer_recovered:
		return {"target":"trailer", "message":"拖挂能力已就绪：到维修站B检查车厢、解除固定，再靠近挂接。"}
	return {}
