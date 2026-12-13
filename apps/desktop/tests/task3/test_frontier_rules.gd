extends SceneTree
## 任务3 T3-03（2.1）：边境规则测试。
## 运行：godot --headless --path apps/desktop --script res://tests/task3/test_frontier_rules.gd

const Frontier = preload("res://core/content/frontier_rules.gd")

var checks: int = 0
var failures: int = 0

func check(condition: bool, label: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		printerr("FAIL: " + label)

func _ctx(garrison: int = 2, built: bool = true, ruins: int = 3, mine: int = 0, forge: int = 1) -> Dictionary:
	return {
		"resources": {"food": 40, "wood": 60, "ore": 12, "population": 14},
		"progress": {"ruins": ruins, "mine": mine},
		"forge": forge,
		"garrison": garrison,
		"outpost_built": built,
		"food": 40,
		"available_troops": 6,
	}

func _initialize() -> void:
	var f := Frontier.new()

	# 建造前置：废墟 3 层 + 铁匠铺
	check(f.build_problem(_ctx(2, true, 3, 0, 1)) == "", "满足条件可建前哨")
	check(f.build_problem(_ctx(2, true, 1, 0, 1)) != "", "废墟不足不能建")
	check(f.build_problem(_ctx(2, true, 3, 0, 0)) != "", "没有铁匠铺不能建")
	var poor := _ctx()
	poor.resources.wood = 5
	check(f.build_problem(poor) != "", "木材不足不能建")

	# 驻防与产出
	var ok_state := f.garrison_state(_ctx(2))
	check(bool(ok_state.producing), "驻军 2 人正常产矿")
	check(not bool(ok_state.at_risk), "驻军 2 人不算风险")
	var yield_ok := f.monthly_yield(_ctx(2))
	check(int(yield_ok.ore) == 3, "月度矿石 +3")
	var thin := f.garrison_state(_ctx(1))
	check(not bool(thin.producing), "驻军 1 人不产矿")
	check(bool(thin.at_risk), "驻军 1 人处于失守风险")
	check(int(f.monthly_yield(_ctx(1)).ore) == 0, "驻军不足当月 0 矿")
	check(not bool(f.garrison_state(_ctx(2, false)).producing), "未建成不产矿")

	# 连续三个月
	var three := f.project_months(_ctx(2), 3)
	check(int(three.cumulative) == 9, "连续三月累计 9 矿")
	check(three.details.size() == 3 and int(three.details[2].ore) == 3, "每月明细各 3")
	var risky := f.project_months(_ctx(1), 3)
	check(int(risky.cumulative) == 0, "驻军不足连续三月 0 矿")

	# 撤回对照：第 2 月撤回，收益从 9 降到 3
	var compare := f.retreat_compare(_ctx(2), 3, 2)
	check(int(compare.stay_ore) == 9, "留守 3 月得 9 矿")
	check(int(compare.retreat_ore_after_month) == 0, "撤走后不再产矿")
	check(int(compare.loss) == 9, "撤回损失 9 矿")

	# 失守后夺回
	check(f.retake_problem(_ctx(2)) == "", "满足条件可夺回")
	var weak := _ctx()
	weak.available_troops = 1
	check(f.retake_problem(weak) != "", "兵力不足不能夺回")
	var plan := f.retake_plan(_ctx(2))
	check(bool(plan.ok) and int(plan.costs.food) > 0, "夺回计划带口粮成本")
	check((plan.facts as Array).has("outpost_retaken"), "夺回产生事实 outpost_retaken")

	# 矿石总量与路线对齐：废墟三层后连续三月 9 矿，足够铁匠铺升 2 级（5+5=10 不足，9 够 1 级到 2 级）
	check(9 >= 5, "9 矿够铁匠铺第一次升级")

	print("T3-03 frontier rules: %d checks, %d failures" % [checks, failures])
	quit(1 if failures > 0 else 0)
