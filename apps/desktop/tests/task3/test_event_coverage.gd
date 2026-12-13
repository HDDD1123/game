extends SceneTree
## 任务3 T3-19（2.1）：事件覆盖与可达性测试 + 每个事件两个选择都能执行。
## 运行：godot --headless --path apps/desktop --script res://tests/task3/test_event_coverage.gd

const Coverage = preload("res://core/content/content_coverage.gd")
const Rules = preload("res://core/content/content_rules.gd")
const RouteGraph = preload("res://core/content/route_graph.gd")

var checks: int = 0
var failures: int = 0

func check(condition: bool, label: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		printerr("FAIL: " + label)

func _codes(result: Dictionary) -> Array:
	var codes := []
	for error in result.get("errors", []):
		codes.append(String((error as Dictionary).get("code", "")))
	return codes

func _ctx() -> Dictionary:
	return {
		"month": 10,
		"resources": {"food": 40, "wood": 60, "ore": 12, "population": 12},
		"buildings": ["trading_post", "outpost_camp"],
		"trade_used_this_month": 0,
		"talents": {}, "assignments": {},
		"unlocked_skills": {}, "points": {},
		"progress": {"ruins": 3, "mine": 2},
		"pending": {},
	}

func _initialize() -> void:
	var coverage := Coverage.new()
	var result := coverage.validate()
	check(result.ok, "默认覆盖校验通过: %s" % str(_codes(result)))
	check(int(result.stats.events) == 24, "24 条事件")
	check(result.stats.choices >= 48, "至少有 48 个选择结果（实际 %d）" % int(result.stats.choices))
	var counts: Dictionary = result.stats.categories
	check(counts.size() == 6, "六个类别")
	for category in counts:
		check(int(counts[category]) == 4, "%s 恰好 4 条" % category)

	# 每个事件的两个选择都能通过 plan（覆盖 T3-19 的「两选择实例」要求）
	var rules := Rules.new()
	# 直接读目录事件
	var catalog := preload("res://core/content/content_catalog.gd").new().catalog()
	var executed := 0
	for event in catalog.get("events", []):
		var event_id := String((event as Dictionary).get("id", ""))
		var choices: Array = (event as Dictionary).get("choices", [])
		for choice in choices:
			var context := _ctx()
			context.pending = {"id": event_id}
			var plan: Dictionary = rules.plan(context, {"kind": "resolve_event", "event_id": event_id, "choice_id": String(choice)})
			check(plan.ok, "事件 %s 的选择 %s 可执行（%s）" % [event_id, str(choice), String(plan.get("problem", ""))])
			if plan.ok:
				executed += 1
	check(executed == 48, "48 个选择全部可执行（实际 %d）" % executed)
	
	# 坏 fixture：事件引用不在路线中的建筑 → 不可达
	var bad_reach := _mutate_trigger_building("watchtower")
	check(_codes(coverage.validate_data(bad_reach, RouteGraph.new().routes())).has("E_UNREACHABLE_EVENT"), "不可达建筑被拒绝")

	# 坏 fixture：冷却缺失
	var bad_cooldown := _mutate_event_field("cooldown_months", null)
	check(_codes(coverage.validate_data(bad_cooldown, RouteGraph.new().routes())).has("E_EVENT_COOLDOWN"), "缺少冷却被拒绝")

	# 坏 fixture：来源非法
	var bad_source := _mutate_event_field("source", "borrowed")
	check(_codes(coverage.validate_data(bad_source, RouteGraph.new().routes())).has("E_EVENT_SOURCE"), "非法来源被拒绝")

	# 坏 fixture：事实名重复
	var bad_facts := _mutate_duplicate_fact()
	check(_codes(coverage.validate_data(bad_facts, RouteGraph.new().routes())).has("E_FACT_DUP"), "重复事实名被拒绝")

	# 坏 fixture：类别不足
	var bad_count := _mutate_drop_event()
	check(_codes(coverage.validate_data(bad_count, RouteGraph.new().routes())).has("E_EVENT_TOTAL"), "事件总数不足被拒绝")

	print("T3-19 event coverage: %d checks, %d failures" % [checks, failures])
	quit(1 if failures > 0 else 0)

func _mutate_trigger_building(building: String) -> Dictionary:
	var c := preload("res://core/content/content_catalog.gd").new().catalog()
	c.events[0].trigger = {"require_building": building}
	return c

func _mutate_event_field(field: String, value) -> Dictionary:
	var c := preload("res://core/content/content_catalog.gd").new().catalog()
	if value == null:
		c.events[0].erase(field)
	else:
		c.events[0][field] = value
	return c

func _mutate_duplicate_fact() -> Dictionary:
	var c := preload("res://core/content/content_catalog.gd").new().catalog()
	c.events[1].facts = c.events[0].facts.duplicate()
	return c

func _mutate_drop_event() -> Dictionary:
	var c := preload("res://core/content/content_catalog.gd").new().catalog()
	c.events.pop_back()
	return c
