extends RefCounted
## 任务3 T3-19（2.1）：事件覆盖与可达性校验。
## 在目录校验之外补：cooldown/source 字段、每类 ≥4、facts 唯一且合法、
## trigger 引用的建筑/进度能在 routes.json 的路线里达成（不可达事件检测）。

const Catalog = preload("res://core/content/content_catalog.gd")
const RouteGraph = preload("res://core/content/route_graph.gd")

const SOURCES := ["original", "wesnoth", "unciv"]
const SITES := ["ruins", "mine"]
const FACT_PATTERN := "^[a-z][a-z0-9_]{2,47}$"

func _err(code: String, path: String, detail: String) -> Dictionary:
	return {"code": code, "path": path, "detail": detail}

func _is_int(value) -> bool:
	return typeof(value) == TYPE_INT or (typeof(value) == TYPE_FLOAT and is_equal_approx(value, round(value)))

## 从 routes.json 收集「哪些建筑在路线里被需要」与「进度上限」。
func route_reachability(routes: Dictionary = {}) -> Dictionary:
	if routes.is_empty():
		routes = RouteGraph.new().routes()
	var buildings := {}
	var max_progress := {"ruins": 0, "mine": 0}
	for route in routes.get("routes", []):
		for stage in (route as Dictionary).get("stages", []):
			for building in ((stage as Dictionary).get("requires_content", {}) as Dictionary).get("buildings", []):
				buildings[String(building)] = true
	return {"buildings": buildings, "max_progress": max_progress}

func validate() -> Dictionary:
	return validate_data(Catalog.new().catalog(), RouteGraph.new().routes())

func validate_data(catalog: Dictionary, routes: Dictionary) -> Dictionary:
	var reach: Dictionary = route_reachability(routes)
	var errors: Array = []
	var events: Array = catalog.get("events", [])
	var counts: Dictionary = {}
	var fact_owner: Dictionary = {}
	var choice_pairs := 0
	for index in (events as Array).size():
		var event: Dictionary = events[index]
		var path := "events[%d]" % index
		var id := String(event.get("id", ""))
		var category := String(event.get("category", ""))
		counts[category] = int(counts.get(category, 0)) + 1
		# 冷却与来源
		if not event.has("cooldown_months") or not _is_int(event.get("cooldown_months")) or int(event.get("cooldown_months")) < 0:
			errors.append(_err("E_EVENT_COOLDOWN", path + ".cooldown_months", "缺少或非法的冷却月数（必须 >=0 整数）"))
		var source := String(event.get("source", ""))
		if not SOURCES.has(source):
			errors.append(_err("E_EVENT_SOURCE", path + ".source", "未知来源标注: %s" % source))
		# 选择数
		var choices: Array = event.get("choices", [])
		if choices.size() < 2:
			errors.append(_err("E_EVENT_CHOICES", path + ".choices", "至少两个选择"))
		else:
			choice_pairs += choices.size()
		# facts：合法字符 + 全局唯一
		var facts: Array = event.get("facts", [])
		if facts.is_empty():
			errors.append(_err("E_EVENT_FACTS", path + ".facts", "需要事实输出"))
		var re := RegEx.new()
		re.compile(FACT_PATTERN)
		for fact in facts:
			var name := String(fact)
			if re.search(name) == null:
				errors.append(_err("E_FACT_FORMAT", path + ".facts", "事实名不合法: %s" % name))
			if fact_owner.has(name) and fact_owner[name] != id:
				errors.append(_err("E_FACT_DUP", path + ".facts", "事实名重复: %s（已被 %s 使用）" % [name, fact_owner[name]]))
			else:
				fact_owner[name] = id
		# 触发可达性
		var trigger: Dictionary = event.get("trigger", {})
		if trigger.has("require_building"):
			var building := String(trigger.require_building)
			if not reach.buildings.has(building):
				errors.append(_err("E_UNREACHABLE_EVENT", path + ".trigger", "事件要求的建筑 %s 不在任何路线阶段中，玩家无法达成" % building))
		if trigger.has("require_progress"):
			for site in (trigger.require_progress as Dictionary):
				if not SITES.has(String(site)):
					errors.append(_err("E_UNREACHABLE_EVENT", path + ".trigger", "未知进度站点: %s" % str(site)))
				elif int(trigger.require_progress[site]) > 3:
					errors.append(_err("E_UNREACHABLE_EVENT", path + ".trigger", "%s 进度上限为 3，需求 %s 不可达" % [str(site), str(trigger.require_progress[site])]))
		if trigger.has("min_month") and trigger.has("max_month") and int(trigger.min_month) > int(trigger.max_month):
			errors.append(_err("E_TRIGGER_RANGE", path + ".trigger", "min_month 大于 max_month"))
	# 每类至少 4 条
	var categories: Array = catalog.get("event_groups", [])
	for category in categories:
		if int(counts.get(String(category), 0)) < 4:
			errors.append(_err("E_EVENT_CATEGORY_FEW", "events", "类别 %s 不足 4 条（现有 %d）" % [str(category), int(counts.get(String(category), 0))]))
	var total := (events as Array).size()
	if total != 24:
		errors.append(_err("E_EVENT_TOTAL", "events", "事件总数应为 24（现有 %d）" % total))
	return {
		"ok": errors.is_empty(),
		"errors": errors,
		"stats": {"events": total, "categories": counts, "facts": fact_owner.size(), "choices": choice_pairs},
	}
