extends SceneTree
## 任务3 T3-10（2.1）：人口平衡测试。
## 运行：godot --headless --path apps/desktop --script res://tests/task3/test_population_rules.gd

const Population = preload("res://core/content/population_rules.gd")

var checks: int = 0
var failures: int = 0

func check(condition: bool, label: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		printerr("FAIL: " + label)

func _ctx(children: int = 3, adults: int = 6, elders: int = 1, food: int = 80, housing: int = 14, months_since: int = 6, month: int = 12) -> Dictionary:
	return {
		"cohorts": {"children": children, "adults": adults, "elders": elders},
		"food": food, "housing_capacity": housing,
		"months_since_birth": months_since, "months": month,
	}

func _initialize() -> void:
	var p := Population.new()

	# 初始混龄：10 人 → 3 儿童 / 6 成人 / 1 老年
	var init := p.initial_cohorts(10)
	check(int(init.children) == 3 and int(init.adults) == 6 and int(init.elders) == 1, "初始 10 人拆成 3/6/1")
	check(int(init.total) == 10, "初始人口守恒")
	check(p.initial_cohorts(20).elders >= 1, "大人口也有老年人（首局能看到退休）")

	# 出生：条件满足时最多 2 个
	var birth := p.birth_check(_ctx())
	check(int(birth.births) == 2, "住房与粮食充足时每轮最多出生 2 人")
	check((birth.blocked_by as Array).is_empty(), "无阻塞原因")

	# 有房缺粮 → 出生被卡
	var hungry := p.birth_check(_ctx(3, 6, 1, 10, 14, 6))
	check(int(hungry.births) == 0, "人均粮不足时不出生")
	check((hungry.blocked_by as Array).has("人均粮不足 1.0"), "阻塞原因标注粮不足")

	# 有粮缺房 → 出生被卡
	var crowded := p.birth_check(_ctx(3, 6, 1, 80, 10, 6))
	check(int(crowded.births) == 0 and (crowded.blocked_by as Array).has("住房已满"), "住房满时不出生")

	# 间隔不足
	var too_soon := p.birth_check(_ctx(3, 6, 1, 80, 14, 1))
	check(int(too_soon.births) == 0 and (too_soon.blocked_by as Array).has("距上次出生不足 6 月"), "间隔不足不出生")

	# 月推进：出生 + 成长 + 退休 + 死亡，且总人口守恒（无外部迁入）
	var next := p.advance_month(_ctx())
	check(next.facts.size() >= 1, "月推进产生事实")
	var sum := int(next.cohorts.children) + int(next.cohorts.adults) + int(next.cohorts.elders)
	check(sum == int(next.total), "队列之和等于总人口")
	check(int(next.total) > 0, "人口仍为正")

	# 确定性：同输入两次结果一致
	var a := p.advance_month(_ctx())
	var b := p.advance_month(_ctx())
	check(a.cohorts == b.cohorts and a.facts == b.facts, "同输入可重放")

	# 两种反例诊断
	var diag_food := p.diagnose(_ctx(3, 6, 1, 5, 20, 6))
	check((diag_food.codes as Array).has("E_HOUSING_OK_FOOD_SHORT"), "诊断出有房缺粮")
	var diag_house := p.diagnose(_ctx(3, 6, 1, 200, 10, 6))
	check((diag_house.codes as Array).has("E_FOOD_OK_HOUSING_FULL"), "诊断出有粮缺房")
	check(String(diag_food.advice).contains("先保粮"), "缺粮给出保粮建议")
	check(String(diag_house.advice).contains("扩建住房"), "缺房给出扩屋建议")

	# 老年死亡折算：100 位老人按 3% → 每月 3 人
	var elders_ctx := _ctx(0, 10, 100, 500, 200, 6)
	var aged := p.advance_month(elders_ctx)
	check(int(aged.cohorts.elders) < 100, "老年人会自然减少")

	print("T3-10 population: %d checks, %d failures" % [checks, failures])
	quit(1 if failures > 0 else 0)
