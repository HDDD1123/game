extends RefCounted
## 任务3 T3-17/18（2.1）：远征取舍与资源沉淀。
## T3-17：同一目标至少两种兵力/装备/补给组合，失败可定位原因，前哨失守后可夺回。
## T3-18：富裕后的持续支出（军饷/医治/储粮/训练）与紧缺时的恢复路线。
## 纯计算：读目录 + 上下文，不修改 Kingdom、不写文件、不随机。

const Catalog = preload("res://core/content/content_catalog.gd")
const Balance = preload("res://core/balance.gd")

var _catalog: RefCounted = null

func _data() -> Dictionary:
	if _catalog == null:
		_catalog = Catalog.new()
	return _catalog.catalog()

func site_rooms(site: String) -> Array:
	var sites: Dictionary = Balance.SITES
	return (sites.get(site, {}) as Dictionary).get("rooms", [])

## 装备加成：铁匠铺等级提供攻击力。
func attack_per_soldier(forge_level: int) -> int:
	return 2 if forge_level >= 2 else 1

## 单房间胜算：兵力×攻击 vs 威胁；返回预估伤亡与结论。
func room_forecast(site: String, room_index: int, troops: int, forge_level: int) -> Dictionary:
	var rooms := site_rooms(site)
	if room_index < 0 or room_index >= rooms.size():
		return {"ok": false, "problem": "房间索引越界", "problem_code": "E_BAD_ROOM"}
	var room: Dictionary = rooms[room_index]
	var attack := attack_per_soldier(forge_level)
	var power := troops * attack
	var threat := int(room.get("threat", 0))
	var win := power >= threat
	var loss := int(floor(float(threat) / float((attack + 2) * 3))) if win else maxi(1, int(ceil(float(threat - power) / 4.0)))
	loss = mini(loss, troops)
	return {"ok": true, "site": site, "room": room_index, "name": String(room.get("name", "")),
		"power": power, "threat": threat, "win": win, "loss": loss, "attack": attack}

## 三种准备组合：省兵 / 均衡 / 重装，返回各自成本与胜算。
func plan_options(site: String, room_index: int, context: Dictionary) -> Dictionary:
	var troops_available := int(context.get("available_troops", 0))
	var forge := int(context.get("forge", 1))
	var options: Array = []
	for config in [{"id": "lean", "troops": 3, "supply": {"food": 6}}, {"id": "balanced", "troops": 5, "supply": {"food": 10}},
			{"id": "heavy", "troops": 8, "supply": {"food": 16, "wood": 4}}]:
		var troops := int(config.troops)
		if troops_available < troops:
			options.append({"id": config.id, "ok": false, "problem": "兵力不足（该组合需 %d 人，现有 %d）" % [troops, troops_available]})
			continue
		var forecast := room_forecast(site, room_index, troops, forge)
		var resources: Dictionary = context.get("resources", {})
		var affordable := true
		for resource in (config.supply as Dictionary):
			if int(resources.get(resource, 0)) < int(config.supply[resource]):
				affordable = false
		options.append({"id": config.id, "ok": affordable, "troops": troops, "supply": config.supply,
			"win": forecast.win, "loss": forecast.loss, "affordable": affordable})
	return {"ok": true, "site": site, "room": room_index, "options": options,
		"recommendation": _recommend(options)}

## 失败归因：战力不足 / 兵力不足 / 补给不足。
func failure_reason(result: Dictionary) -> Dictionary:
	if bool(result.get("ok", true)) and bool(result.get("win", false)):
		return {"code": "E_NOT_FAILED", "detail": "并未失败"}
	if not bool(result.get("affordable", true)):
		return {"code": "E_SUPPLY", "detail": "补给不足，无法按该组合出征"}
	if int(result.get("power", 0)) < int(result.get("threat", 0)):
		return {"code": "E_POWER", "detail": "战力 %d < 威胁 %d，需要更多兵力或铁匠铺升级" % [int(result.get("power", 0)), int(result.get("threat", 0))]}
	return {"code": "E_UNKNOWN", "detail": "需要结合战斗日志排查"}

func _recommend(options: Array) -> Dictionary:
	for option in options:
		var item: Dictionary = option
		if bool(item.get("ok", false)) and bool(item.get("win", false)):
			return item
	return {"ok": false, "problem": "没有任何组合能保证胜利，建议先升级铁匠铺或扩军"}

## T3-18：富裕时的持续支出（每月）。
func monthly_sinks(context: Dictionary) -> Dictionary:
	var soldiers := int(context.get("trained_soldiers", 0)) + int(context.get("garrison", 0))
	var wounded := int(context.get("wounded", 0))
	var granary := 1 if (context.get("buildings", []) as Array).has("granary") else 0
	var sinks := {
		"wages": {"food": soldiers},
		"healing": {"food": wounded * 1},
		"storage": {"food": granary * 1},
		"training": {"food": 1 if soldiers > 0 else 0, "wood": 1 if soldiers > 0 else 0},
	}
	var total := {}
	for key in sinks:
		for resource in sinks[key]:
			total[resource] = int(total.get(resource, 0)) + int(sinks[key][resource])
	return {"ok": true, "sinks": sinks, "total": total}

## 紧缺时的恢复路线：按优先级给出唯一可执行动作。
func recovery_route(context: Dictionary) -> Dictionary:
	var resources: Dictionary = context.get("resources", {})
	var population := int(resources.get("population", 0))
	var food := int(resources.get("food", 0))
	var wood := int(resources.get("wood", 0))
	if food < population * 2:
		if wood >= 12:
			return {"action": "sell_or_build_housing", "detail": "先保粮：木材换粮或扩建住房摊薄口粮"}
		return {"action": "harvest_farm", "detail": "先保粮：立刻收粮，不要出征"}
	if wood < 12:
		return {"action": "build_housing", "detail": "木材见底：优先扩屋提高木材产出"}
	if int(context.get("trained_soldiers", 0)) == 0:
		return {"action": "train_two", "detail": "有余粮：训练 2 人打开边境线"}
	return {"action": "steady", "detail": "资源健康：保持收粮节奏"}

## 资源沉淀检查：富裕时是否有持续支出（T3-18 的可测断言）。
func has_ongoing_sinks(context: Dictionary) -> bool:
	var total: Dictionary = monthly_sinks(context).total
	return int(total.get("food", 0)) + int(total.get("wood", 0)) > 0
