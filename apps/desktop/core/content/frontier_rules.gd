extends RefCounted
## 任务3 T3-03（2.1）：边境规则（废墟→矿井、驻防、失守、夺回、连续三月产矿）。
## 纯计算：读目录 + 上下文，不改 Kingdom、不写文件、不随机；执行由 DSH2 的核心负责。

const Catalog = preload("res://core/content/content_catalog.gd")

var _catalog: RefCounted = null

func _data() -> Dictionary:
	if _catalog == null:
		_catalog = Catalog.new()
	return _catalog.catalog()

func _building(id: String) -> Dictionary:
	for building in _data().get("buildings", []):
		if String((building as Dictionary).get("id", "")) == id:
			return building
	return {}

func config(building_id: String = "outpost_camp") -> Dictionary:
	var building := _building(building_id)
	for effect in building.get("effects", []):
		if String((effect as Dictionary).get("type", "")) == "monthly_yield":
			return effect.get("args", {})
	return {}

func risk_config(building_id: String = "outpost_camp") -> Dictionary:
	for effect in _building(building_id).get("effects", []):
		if String((effect as Dictionary).get("type", "")) == "risk_modifier":
			return effect.get("args", {})
	return {}

## 可否建造：废墟 3 层 + 铁匠铺 ≥1 + 资源够。
func build_problem(context: Dictionary, building_id: String = "outpost_camp") -> String:
	var building := _building(building_id)
	if building.is_empty():
		return "未知建筑: %s" % building_id
	var unlock: Dictionary = building.get("unlock", {})
	var progress: Dictionary = context.get("progress", {})
	for site in unlock.get("require_progress", {}):
		if int(progress.get(site, 0)) < int(unlock.require_progress[site]):
			return "%s 进度不足（需要 %d）。" % [str(site), int(unlock.require_progress[site])]
	if int(context.get("forge", 0)) < 1:
		return "需要先建成铁匠铺。"
	var resources: Dictionary = context.get("resources", {})
	for resource in (building.get("cost", {}) as Dictionary):
		if int(resources.get(resource, 0)) < int((building.get("cost", {}) as Dictionary)[resource]):
			return "%s 不足。" % resource
	return ""

## 驻防状态：驻军人数、是否达标、是否会失守。
func garrison_state(context: Dictionary, building_id: String = "outpost_camp") -> Dictionary:
	var cfg := config(building_id)
	var risk := risk_config(building_id)
	var required := int(cfg.get("requires_garrison", 0))
	var garrison := int(context.get("garrison", 0))
	var danger := int(risk.get("loss_threshold_garrison", required))
	var built := bool(context.get("outpost_built", false))
	return {
		"built": built,
		"garrison": garrison,
		"required": required,
		"danger_threshold": danger,
		"producing": built and garrison >= required,
		"at_risk": built and garrison < danger,
		"warning_months": int(risk.get("warning_months", 0)),
	}

## 单月产出：只有建成且驻军达标才产矿。
func monthly_yield(context: Dictionary, building_id: String = "outpost_camp") -> Dictionary:
	var cfg := config(building_id)
	var state := garrison_state(context, building_id)
	if not bool(state.producing):
		return {"ok": true, "ore": 0, "reason": "未建成或驻军不足，本月不产矿", "state": state}
	return {"ok": true, "ore": int(cfg.get("ore", 0)), "reason": "", "state": state}

## 连续 N 月投影：驻军保持不变，返回累计与每月明细。
func project_months(context: Dictionary, months: int = 3, building_id: String = "outpost_camp") -> Dictionary:
	var cfg := config(building_id)
	var state := garrison_state(context, building_id)
	var ore_per_month := int(cfg.get("ore", 0)) if bool(state.producing) else 0
	var mine_progress := int((context.get("progress", {}) as Dictionary).get("mine", 0))
	var details: Array = []
	var cumulative := 0
	for month in months:
		# 失守后不再产矿：用风险判定作为每月的闸门
		var lost := bool(state.at_risk) and mine_progress < 3
		var ore := 0 if lost else ore_per_month
		cumulative += ore
		details.append({"month": month + 1, "ore": ore, "lost": lost})
	return {"ok": true, "months": months, "ore_per_month": ore_per_month, "cumulative": cumulative, "details": details}

## 撤回对照：第 K 月撤回，比较已得收益。
func retreat_compare(context: Dictionary, months: int = 3, retreat_after: int = 1, building_id: String = "outpost_camp") -> Dictionary:
	var stay := project_months(context, months, building_id)
	var retreat_ctx: Dictionary = context.duplicate(true)
	retreat_ctx["garrison"] = 0
	var leave := project_months(retreat_ctx, months, building_id)
	return {
		"stay_ore": int(stay.cumulative),
		"retreat_ore_after_month": int(leave.cumulative),
		"retreat_month": retreat_after,
		"loss": int(stay.cumulative) - int(leave.cumulative),
	}

## 夺回条件：失守后需要先清剿（废墟/矿井进度不再下降），并保证驻军达标。
func retake_problem(context: Dictionary, building_id: String = "outpost_camp") -> String:
	var state := garrison_state(context, building_id)
	if not bool(state.built):
		return "前哨尚未建成。"
	var troops := int(context.get("available_troops", 0))
	if troops < 2:
		return "至少需要 2 人执行夺回。"
	if int(context.get("food", 0)) < troops:
		return "出征口粮不足。"
	return ""

func retake_plan(context: Dictionary, building_id: String = "outpost_camp") -> Dictionary:
	var problem := retake_problem(context, building_id)
	if not problem.is_empty():
		return {"ok": false, "problem": problem, "costs": {}, "effects": []}
	var troops := int(context.get("available_troops", 0))
	return {
		"ok": true,
		"problem": "",
		"costs": {"food": troops, "population": 0},
		"effects": [{"type": "garrison_delta", "args": {"building_id": building_id, "garrison": 2}}],
		"facts": ["outpost_retaken"],
	}
