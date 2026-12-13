extends RefCounted
## 任务3 T3-02（2.1）：粮贸规则（商栈限额/手续费/备荒/紧急购粮）。
## 纯计算：读目录配置 + 上下文，不改 Kingdom、不写文件、不随机。
## 与 content_rules.plan("trade_resources") 共用同一套价格来源（目录），不另立价格表。

const Catalog = preload("res://core/content/content_catalog.gd")

var _catalog: RefCounted = null

func _data() -> Dictionary:
	if _catalog == null:
		_catalog = Catalog.new()
	return _catalog.catalog()

func _trade_config(building_id: String = "trading_post") -> Dictionary:
	for building in _data().get("buildings", []):
		if String((building as Dictionary).get("id", "")) != building_id:
			continue
		for effect in building.get("effects", []):
			if String((effect as Dictionary).get("type", "")) == "trade_limit":
				return effect.get("args", {})
	return {}

## 备荒/紧急状态：food 与 reserve 阈值对比。
func reserve_state(context: Dictionary, building_id: String = "trading_post") -> Dictionary:
	var config := _trade_config(building_id)
	var reserve: Dictionary = config.get("reserve", {})
	var food := int((context.get("resources", {}) as Dictionary).get("food", 0))
	var floor_normal := int(reserve.get("food_floor", 0))
	var floor_emergency := int(reserve.get("emergency_floor", 0))
	var max_units := int(reserve.get("max_emergency_units", 0))
	return {
		"food": food,
		"food_floor": floor_normal,
		"emergency_floor": floor_emergency,
		"below_floor": food < floor_normal,
		"emergency": food < floor_emergency,
		"max_emergency_units": max_units,
	}

## 报价：返回成本、所得、手续费、剩余额度与净变化。
func quote(offer_id: String, quantity: int, context: Dictionary, building_id: String = "trading_post") -> Dictionary:
	if not (context.get("buildings", []) as Array).has(building_id):
		return _fail("尚未建成商栈。", "E_MISSING_BUILDING")
	var config := _trade_config(building_id)
	if config.is_empty():
		return _fail("该建筑没有交易能力。", "E_NO_TRADE")
	if quantity < 1 or quantity > 99:
		return _fail("数量必须是 1-99 的整数。", "E_BAD_RANGE")
	var buy: Dictionary = config.get("buy", {})
	var sell: Dictionary = config.get("sell", {})
	if not buy.has(offer_id) and not sell.has(offer_id):
		return _fail("未知交易项: %s" % offer_id, "E_UNKNOWN_REF")
	var used := int(context.get("trade_used_this_month", 0))
	var limit := int(config.get("monthly_units", 0))
	if used + quantity > limit:
		return _fail("本月额度不足（已用 %d/%d）。" % [used, limit], "E_TRADE_LIMIT")
	var fee := float(config.get("fee_percent", 0)) / 100.0
	var costs := {}
	var gains := {}
	if buy.has(offer_id):
		for resource in (buy[offer_id] as Dictionary):
			costs[resource] = int(ceil(float(buy[offer_id][resource]) * quantity * (1.0 + fee)))
		gains[offer_id] = quantity
	else:
		costs[offer_id] = quantity
		for resource in (sell[offer_id] as Dictionary):
			gains[resource] = int(floor(float(sell[offer_id][resource]) * quantity * (1.0 - fee)))
	var resources: Dictionary = context.get("resources", {})
	for resource in costs:
		if int(resources.get(resource, 0)) < int(costs[resource]):
			return _fail("%s 不足（需要 %d）。" % [resource, int(costs[resource])], "E_INSUFFICIENT")
	var arbitrage := _arbitrage(buy, sell, fee)
	if not arbitrage.is_empty():
		return _fail("交易配置存在无成本套利: %s" % arbitrage, "E_ARBITRAGE")
	return {
		"ok": true,
		"problem": "",
		"problem_code": "",
		"offer_id": offer_id,
		"quantity": quantity,
		"costs": costs,
		"gains": gains,
		"fee_percent": int(config.get("fee_percent", 0)),
		"quota_left": limit - used - quantity,
		"monthly_limit": limit,
		"reserve": reserve_state(context, building_id),
	}

## 紧急购粮：粮低于 emergency_floor 时，按额度上限给出建议购买量。
func emergency_plan(offer_id: String, context: Dictionary, building_id: String = "trading_post") -> Dictionary:
	var state := reserve_state(context, building_id)
	if not state.emergency:
		return {"needed": false, "quantity": 0, "reason": "粮仓高于紧急阈值，无需紧急购粮"}
	var config := _trade_config(building_id)
	var limit := int(config.get("monthly_units", 0))
	var used := int(context.get("trade_used_this_month", 0))
	var quota := maxi(0, limit - used)
	var quantity := mini(mini(int(state.max_emergency_units), quota), 99)
	if quantity <= 0:
		return {"needed": true, "quantity": 0, "reason": "本月额度已用尽，无法紧急购粮"}
	var quoted := quote(offer_id, quantity, context, building_id)
	return {
		"needed": true,
		"quantity": quantity if quoted.ok else 0,
		"reason": "" if quoted.ok else String(quoted.problem),
		"quote": quoted,
	}

## 反例：同一 offer 反向套利的净损失（用目录价格算，不依赖库存）。
func loss_counterexample(context: Dictionary, building_id: String = "trading_post") -> Dictionary:
	var config := _trade_config(building_id)
	var buy: Dictionary = config.get("buy", {})
	var sell: Dictionary = config.get("sell", {})
	var fee := float(config.get("fee_percent", 0)) / 100.0
	var food_cost_wood := 0.0
	if buy.has("food"):
		food_cost_wood = float(buy.food.get("wood", 0)) * (1.0 + fee)
	var wood_yield_food := 0.0
	if sell.has("wood"):
		wood_yield_food = float(sell.wood.get("food", 0)) * (1.0 - fee)
	# 1 粮 → 需要 wood 成本；若把这份粮食换成木材再买回，净损失
	var notes := {
		"food_unit_cost_wood": food_cost_wood,
		"wood_unit_yield_food": wood_yield_food,
		"round_trip_loss_per_food": food_cost_wood - (wood_yield_food * food_cost_wood if wood_yield_food > 0.0 else 0.0),
	}
	return {
		"profitable": false,
		"notes": notes,
		"example": "买 1 粮需 %.1f 木；卖 %.1f 木只换回 %.1f 粮，来回一趟净亏。" % [food_cost_wood, 1.0 / maxf(wood_yield_food, 0.0001), wood_yield_food],
	}

func _arbitrage(buy: Dictionary, sell: Dictionary, fee: float) -> String:
	for a in sell:
		for b in (sell[a] as Dictionary):
			if not buy.has(b) or not (buy[b] as Dictionary).has(a):
				continue
			var out_rate := float(sell[a][b]) * (1.0 - fee)
			var back_rate := float(buy[b][a]) * (1.0 + fee)
			if out_rate >= back_rate:
				return "%s→%s→%s" % [a, b, a]
	return ""

func _fail(problem: String, code: String) -> Dictionary:
	return {"ok": false, "problem": problem, "problem_code": code, "costs": {}, "gains": {}, "quota_left": 0, "monthly_limit": 0, "reserve": {}}
