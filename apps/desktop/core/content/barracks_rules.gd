extends RefCounted
## 任务3 T3-05（2.1）：军营与医馆（训练/维持/伤病/治疗返岗）。
## 纯计算：读目录 services 配置 + 上下文，不修改 Kingdom、不写文件、不随机。

const Catalog = preload("res://core/content/content_catalog.gd")

var _catalog: RefCounted = null

func _data() -> Dictionary:
	if _catalog == null:
		_catalog = Catalog.new()
	return _catalog.catalog()

func config(service: String) -> Dictionary:
	var services = _data().get("services", null)
	if typeof(services) != TYPE_DICTIONARY:
		return {}
	var cfg = (services as Dictionary).get(service, null)
	return cfg if typeof(cfg) == TYPE_DICTIONARY else {}

## 训练报价：costs = 单位成本 × 人数；受军营容量与资源限制。
func train_plan(context: Dictionary, count: int) -> Dictionary:
	var cfg := config("barracks")
	if cfg.is_empty():
		return _fail("军营配置缺失。", "E_SERVICE_CONFIG")
	var cap := int(cfg.get("max_trained", 0))
	var trained := int(context.get("trained_soldiers", 0))
	if count < 1 or trained + count > cap:
		return _fail("超出军营容量（%d/%d）。" % [trained, cap], "E_CAPACITY")
	var costs := {}
	for resource in (cfg.get("train_cost", {}) as Dictionary):
		costs[resource] = int((cfg.get("train_cost", {}) as Dictionary)[resource]) * count
	var resources: Dictionary = context.get("resources", {})
	for resource in costs:
		if int(resources.get(resource, 0)) < int(costs[resource]):
			return _fail("%s 不足（需要 %d）。" % [resource, int(costs[resource])], "E_INSUFFICIENT")
	return {"ok": true, "problem": "", "problem_code": "", "costs": costs, "count": count,
		"facts": ["soldiers_trained:%d" % count]}

## 月度维持：每个在训/在役士兵吃口粮。
func monthly_upkeep(context: Dictionary) -> Dictionary:
	var cfg := config("barracks")
	var upkeep_cfg: Dictionary = cfg.get("upkeep_per_soldier_month", {})
	var soldiers := int(context.get("trained_soldiers", 0)) + int(context.get("garrison", 0))
	var costs := {}
	for resource in upkeep_cfg:
		costs[resource] = int(upkeep_cfg[resource]) * soldiers
	return {"ok": true, "soldiers": soldiers, "costs": costs}

## 受伤：把损失转为伤兵（进入医馆队列）。
func register_wounded(context: Dictionary, count: int) -> Dictionary:
	var cfg := config("infirmary")
	if cfg.is_empty():
		return _fail("医馆配置缺失。", "E_SERVICE_CONFIG")
	var capacity := int(cfg.get("capacity", 0))
	var current := int(context.get("wounded", 0))
	if count < 1 or current + count > capacity:
		return _fail("医馆容量不足（%d/%d）。" % [current, capacity], "E_CAPACITY")
	return {"ok": true, "problem": "", "wounded": current + count, "heal_months": int(cfg.get("heal_months", 1)),
		"facts": ["wounded_added:%d" % count]}

## 治疗报价：按人数扣粮木，返回返岗人数。
func heal_plan(context: Dictionary, count: int) -> Dictionary:
	var cfg := config("infirmary")
	var wounded := int(context.get("wounded", 0))
	if count < 1 or count > wounded:
		return _fail("没有足够的伤兵（现有 %d）。" % wounded, "E_NO_WOUNDED")
	var costs := {}
	for resource in (cfg.get("heal_cost_per_wounded", {}) as Dictionary):
		costs[resource] = int((cfg.get("heal_cost_per_wounded", {}) as Dictionary)[resource]) * count
	var resources: Dictionary = context.get("resources", {})
	for resource in costs:
		if int(resources.get(resource, 0)) < int(costs[resource]):
			return _fail("%s 不足（需要 %d）。" % [resource, int(costs[resource])], "E_INSUFFICIENT")
	return {"ok": true, "problem": "", "costs": costs, "heal": count,
		"months": int(cfg.get("heal_months", 1)), "facts": ["healed:%d" % count]}

## 月推进：伤兵倒计时，到期返岗。
func tick_wounds(context: Dictionary, months: int = 1) -> Dictionary:
	var wounded := int(context.get("wounded", 0))
	var progress := int(context.get("wounded_months_done", 0))
	var need := int(config("infirmary").get("heal_months", 1))
	var done := progress + months
	var recovered := wounded if done >= need else 0
	var remaining := 0 if recovered > 0 else wounded
	return {"ok": true, "recovered": recovered, "remaining": remaining, "months_done": mini(done, need)}

## 收益/代价对照（供文档与决策使用）。
func cost_benefit(context: Dictionary, soldiers: int, months: int = 12) -> Dictionary:
	var cfg := config("barracks")
	var upkeep: Dictionary = cfg.get("upkeep_per_soldier_month", {})
	var food_upkeep := int(upkeep.get("food", 0)) * soldiers * months
	var train: Dictionary = cfg.get("train_cost", {})
	var train_total := {}
	for resource in train:
		train_total[resource] = int(train[resource]) * soldiers
	return {
		"food_upkeep_over_months": food_upkeep,
		"train_cost_total": train_total,
		"casualty_reduction_percent": int(cfg.get("casualty_reduction_percent", 0)),
		"note": "%d 名士兵 %d 个月维持需粮 %d；训练一次性花费 %s" % [soldiers, months, food_upkeep, str(train_total)],
	}

func _fail(problem: String, code: String) -> Dictionary:
	return {"ok": false, "problem": problem, "problem_code": code}
