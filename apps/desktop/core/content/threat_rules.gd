extends RefCounted
## 任务3 T3-13/14（2.1）：威胁时钟与魔王阶段。
## 纯计算：读目录 threat 配置 + 上下文，不修改 Kingdom、不写文件、不随机。
## 只在「有效游戏月」推进（由调用方决定是否 tick），关闭游戏不累计。

const Catalog = preload("res://core/content/content_catalog.gd")

var _catalog: RefCounted = null

func _data() -> Dictionary:
	if _catalog == null:
		_catalog = Catalog.new()
	return _catalog.catalog()

func config() -> Dictionary:
	var threat = _data().get("threat", null)
	return threat if typeof(threat) == TYPE_DICTIONARY else {}

func site_config(site: String) -> Dictionary:
	return (config().get("sites", {}) as Dictionary).get(site, {})

## 单地威胁状态：calm / warning / attacked，附冷却可用性。
func site_status(context: Dictionary, site: String) -> Dictionary:
	var cfg := site_config(site)
	if cfg.is_empty():
		return {"ok": false, "problem": "未知地点: %s" % site, "problem_code": "E_UNKNOWN_SITE"}
	var elapsed := int((context.get("threat", {}) as Dictionary).get(site, {}).get("months_since_clear", 0))
	var warning := int(cfg.get("warning_month", 4))
	var attack := int(cfg.get("attack_month", 6))
	var cooldown := int(cfg.get("cooldown_months", 4))
	var last_response := int((context.get("threat", {}) as Dictionary).get(site, {}).get("months_since_response", 999))
	var status := "calm"
	if elapsed >= attack:
		status = "attacked"
	elif elapsed >= warning:
		status = "warning"
	return {
		"ok": true, "site": site, "status": status,
		"months_since_clear": elapsed, "warning_month": warning, "attack_month": attack,
		"cooldown_ready": last_response >= cooldown,
		"months_to_warning": maxi(0, warning - elapsed),
		"months_to_attack": maxi(0, attack - elapsed),
	}

## 推进若干有效游戏月（两地各自计时）。
func tick_sites(context: Dictionary, months: int = 1) -> Dictionary:
	var threat: Dictionary = (context.get("threat", {}) as Dictionary).duplicate(true)
	for site in (config().get("sites", {}) as Dictionary):
		var record: Dictionary = threat.get(site, {"months_since_clear": 0, "months_since_response": 999})
		record["months_since_clear"] = int(record.get("months_since_clear", 0)) + months
		record["months_since_response"] = int(record.get("months_since_response", 999)) + months
		threat[site] = record
	return {"ok": true, "threat": threat, "months": months}

## 三种响应：守城 / 出征清剿 / 付物资避损。
func response_plan(context: Dictionary, site: String, option: String) -> Dictionary:
	var responses: Dictionary = config().get("responses", {})
	if not responses.has(option):
		return _fail("未知响应方式: %s" % option, "E_UNKNOWN_RESPONSE")
	var cfg: Dictionary = responses[option]
	var troops := int(context.get("available_troops", 0))
	var needed := int(cfg.get("troops", 0))
	if needed > 0 and troops < needed:
		return _fail("需要 %d 名士兵，现有 %d。" % [needed, troops], "E_INSUFFICIENT_TROOPS")
	var costs := {}
	for resource in (cfg.get("cost", {}) as Dictionary):
		costs[resource] = int((cfg.get("cost", {}) as Dictionary)[resource])
		var resources: Dictionary = context.get("resources", {})
		if int(resources.get(resource, 0)) < int(costs[resource]):
			return _fail("%s 不足（需要 %d）。" % [resource, int(costs[resource])], "E_INSUFFICIENT")
	return {
		"ok": true, "problem": "", "problem_code": "", "site": site, "option": option,
		"costs": costs, "troops": needed,
		"resets_threat": bool(cfg.get("reset_threat", false)),
		"loss_percent": int(cfg.get("resource_loss_percent", 100)),
		"facts": ["threat_response:%s:%s" % [site, option]],
	}

## 结算袭击：损失受上限约束；清剿会重置计时。
func resolve_attack(context: Dictionary, site: String, option: String) -> Dictionary:
	var plan := response_plan(context, site, option)
	if not plan.ok:
		return plan
	var cfg := site_config(site)
	var cap: Dictionary = cfg.get("loss_cap", {})
	var percent := int(plan.loss_percent)
	var losses := {}
	for resource in cap:
		losses[resource] = int(floor(float(cap[resource]) * float(percent) / 100.0))
	var threat: Dictionary = (context.get("threat", {}) as Dictionary).duplicate(true)
	var record: Dictionary = threat.get(site, {"months_since_clear": 0, "months_since_response": 999})
	if bool(plan.resets_threat):
		record["months_since_clear"] = 0
	else:
		# 未清剿：袭击后计时回落到预警起点，保留下一次威胁
		record["months_since_clear"] = int(cfg.get("warning_month", 4))
	record["months_since_response"] = 0
	threat[site] = record
	return {
		"ok": true, "problem": "", "problem_code": "", "site": site, "option": option,
		"costs": plan.costs, "losses": losses, "threat": threat,
		"facts": ["threat_settled:%s:%s" % [site, option]],
	}

## 魔王阶段：按实际未处置危机累计取最高档。
func boss_stage(crises: int) -> Dictionary:
	var stages: Array = (config().get("boss", {}) as Dictionary).get("stages", [])
	var chosen: Dictionary = {"at_crises": 0, "production_percent": 100, "combat_delta": 0}
	for stage in stages:
		if crises >= int((stage as Dictionary).get("at_crises", 0)):
			chosen = stage
	return chosen

## 胜利降低危机级别（不低于 0）。
func boss_win(crises: int) -> int:
	return maxi(0, crises - int((config().get("boss", {}) as Dictionary).get("win_reduces_by", 1)))

func _fail(problem: String, code: String) -> Dictionary:
	return {"ok": false, "problem": problem, "problem_code": code}
