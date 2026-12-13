extends SceneTree
## 任务3 T3-06（2.1）：技能目录 24 节点对齐测试。
## 运行：godot --headless --path apps/desktop --script res://tests/task3/test_skill_catalog.gd

const Catalog = preload("res://core/content/content_catalog.gd")

var checks: int = 0
var failures: int = 0

func check(condition: bool, label: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		printerr("FAIL: " + label)

func _initialize() -> void:
	var catalog := Catalog.new()
	var data := catalog.catalog()
	var trees: Dictionary = data.get("skills", {}).get("trees", {})
	var expected := {"farm": 6, "housing": 6, "forge": 6, "trading_post": 3, "outpost_camp": 3}
	var total := 0
	for tree_id in expected:
		var nodes: Array = trees.get(tree_id, {}).get("nodes", [])
		total += nodes.size()
		check(nodes.size() == expected[tree_id], "%s 应有 %d 节点（实际 %d）" % [tree_id, expected[tree_id], nodes.size()])
	check(total == 24, "五树合计 24 节点（实际 %d）" % total)
	check(trees.size() == 5, "五棵树")

	# 旧 ID 必须保留（9 个）
	var legacy := ["farm_tools", "farm_irrigation", "farm_rotation", "housing_beams", "housing_lofts",
		"housing_cooperation", "forge_basics", "forge_blades", "forge_tooling"]
	var ids := {}
	for tree_id in trees:
		for node in trees[tree_id].get("nodes", []):
			ids[String((node as Dictionary).get("id", ""))] = node
	for legacy_id in legacy:
		check(ids.has(legacy_id), "旧节点保留: %s" % legacy_id)
		check(bool((ids.get(legacy_id, {}) as Dictionary).get("legacy", false)), "旧节点标记 legacy: %s" % legacy_id)

	# 每个节点都有有效前置结构、可测效果与点数成本
	var known_effects := ["farm_yield_flat", "drought_percentage_points", "natural_growth_percent",
		"housing_flat", "wood_percent", "attack_flat", "equipment_discount_percent",
		"housing_capacity", "growth_modifier", "monthly_yield", "trade_limit", "risk_modifier",
		"attack_modifier", "skill_unlock"]
	var measurable := 0
	var conditional_or_tradeoff := 0
	for tree_id in trees:
		var nodes: Array = trees[tree_id].get("nodes", [])
		for index in nodes.size():
			var node: Dictionary = nodes[index]
			var node_id := String(node.get("id", ""))
			var cost: Dictionary = node.get("cost", {})
			check(int(cost.get("points", 0)) >= 1, "%s 有点数成本" % node_id)
			var effect: Dictionary = node.get("effect", {})
			check(known_effects.has(String(effect.get("type", ""))), "%s 效果类型合法" % node_id)
			var has_amount := effect.has("amount") or (effect.get("args", {}) as Dictionary).size() > 0 or effect.has("conditional") or effect.has("tradeoff")
			check(has_amount, "%s 效果可测（有数值/参数/条件）" % node_id)
			if has_amount:
				measurable += 1
			if effect.has("conditional") or effect.has("tradeoff"):
				conditional_or_tradeoff += 1
			# 非根节点（非 legacy 第一层）必须有前置
			if index > 0:
				check((node.get("requires", []) as Array).size() >= 1, "%s 有前置" % node_id)
	check(measurable == 24, "24 个节点效果均可测（实际 %d）" % measurable)
	check(conditional_or_tradeoff >= 4, "至少有 4 个条件/代价型节点（实际 %d）" % conditional_or_tradeoff)

	# 目录整体仍然通过校验（含循环前置、旧 ID、事件类别等）
	var result := catalog.validate()
	check(result.ok, "目录校验通过: %s" % str(result.errors.slice(0, 2)))

	print("T3-06 skill catalog: %d checks, %d failures" % [checks, failures])
	quit(1 if failures > 0 else 0)
