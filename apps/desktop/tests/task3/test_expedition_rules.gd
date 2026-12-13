extends SceneTree
## 任务3 T3-17/18（2.1）：远征取舍与资源沉淀测试。
## 运行：godot --headless --path apps/desktop --script res://tests/task3/test_expedition_rules.gd

const Expedition = preload("res://core/content/expedition_rules.gd")

var checks: int = 0
var failures: int = 0

func check(condition: bool, label: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		printerr("FAIL: " + label)

func _ctx(troops: int = 8, food: int = 40, wood: int = 40, forge: int = 1) -> Dictionary:
	return {"available_troops": troops, "forge": forge,
		"resources": {"food": food, "wood": wood, "ore": 10, "population": 14},
		"trained_soldiers": 0, "garrison": 0, "wounded": 0, "buildings": []}

func _initialize() -> void:
	var e := Expedition.new()

	# 房间预测：废墟入口 威胁 9，3 兵 ×1 攻击 = 3 → 输；10 兵 = 10 → 赢
	var weak := e.room_forecast("ruins", 0, 3, 1)
	check(not bool(weak.win) and int(weak.threat) == 9, "3 兵打不过入口（威胁 9）")
	var strong := e.room_forecast("ruins", 0, 10, 1)
	check(bool(strong.win), "10 兵能过入口")
	check(int(e.room_forecast("ruins", 0, 6, 1).loss) > 0, "胜利也有伤亡")
	check(int(e.room_forecast("ruins", 0, 10, 2).power) == 20, "铁匠铺 2 级攻击翻倍")
	check(e.room_forecast("ruins", 9, 5, 1).problem_code == "E_BAD_ROOM", "越界房间被拒")

	# 三种组合：同一目标至少两种可行
	var options := e.plan_options("ruins", 1, _ctx(10, 60, 60, 2))
	check(options.ok, "组合规划成功")
	check((options.options as Array).size() == 3, "提供三种准备组合")
	var ids := []
	for option in options.options:
		ids.append(String(option.id))
	check(ids == ["lean", "balanced", "heavy"], "组合顺序 lean/balanced/heavy")
	check(bool(options.recommendation.win), "给出可胜推荐")

	# 兵力不足时组合标记不可行
	var few := e.plan_options("ruins", 0, _ctx(2, 20, 20, 1))
	var all_blocked := true
	for option in few.options:
		if bool(option.get("ok", false)):
			all_blocked = false
	check(all_blocked, "2 兵时所有组合都不可行")

	# 失败归因
	var reasons := e.failure_reason(weak)
	check(String(reasons.code) == "E_POWER", "战力不足归因为 E_POWER")
	var poor := e.plan_options("ruins", 1, _ctx(10, 2, 60, 2))
	var supply_fail := {}
	for option in poor.options:
		if String(option.id) == "heavy":
			supply_fail = option
	check(String(e.failure_reason(supply_fail).code) == "E_SUPPLY", "补给不足归因为 E_SUPPLY")
	check(String(e.failure_reason({"ok": true, "win": true}).code) == "E_NOT_FAILED", "胜利不算失败")

	# 资源沉淀：有兵有伤员就会持续支出
	var sinks := e.monthly_sinks({"trained_soldiers": 4, "garrison": 2, "wounded": 2, "buildings": ["granary"]})
	check(int(sinks.total.food) == 4 + 2 + 1 + 1 + 2, "每月总支出（军饷6+训练1+储粮1+医治2=10）")
	check(int(sinks.total.wood) == 1, "训练耗木 1")
	check(e.has_ongoing_sinks({"trained_soldiers": 4, "garrison": 0, "wounded": 0, "buildings": []}), "富裕时有持续支出")
	check(not e.has_ongoing_sinks({"trained_soldiers": 0, "garrison": 0, "wounded": 0, "buildings": []}), "无兵无伤时无沉淀支出")

	# 紧缺恢复路线
	var starving := e.recovery_route({"resources": {"food": 5, "wood": 40, "population": 12}})
	check(String(starving.action) == "sell_or_build_housing", "缺粮优先保粮")
	var no_wood := e.recovery_route({"resources": {"food": 100, "wood": 5, "population": 12}})
	check(String(no_wood.action) == "build_housing", "缺木优先扩屋")
	var no_army := e.recovery_route({"resources": {"food": 100, "wood": 100, "population": 12}, "trained_soldiers": 0})
	check(String(no_army.action) == "train_two", "有余粮时开边境线")

	print("T3-17/18 expedition: %d checks, %d failures" % [checks, failures])
	quit(1 if failures > 0 else 0)
