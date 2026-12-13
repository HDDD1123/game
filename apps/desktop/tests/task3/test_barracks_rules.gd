extends SceneTree
## 任务3 T3-05（2.1）：军营医馆测试。
## 运行：godot --headless --path apps/desktop --script res://tests/task3/test_barracks_rules.gd

const Barracks = preload("res://core/content/barracks_rules.gd")

var checks: int = 0
var failures: int = 0

func check(condition: bool, label: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		printerr("FAIL: " + label)

func _ctx(soldiers: int = 0, wounded: int = 0, food: int = 40, wood: int = 40) -> Dictionary:
	return {
		"resources": {"food": food, "wood": wood, "ore": 10, "population": 14},
		"trained_soldiers": soldiers, "garrison": 0, "wounded": wounded, "wounded_months_done": 0,
	}

func _initialize() -> void:
	var b := Barracks.new()

	# 训练：2 人 = 粮 8 + 木 4
	var train := b.train_plan(_ctx(), 2)
	check(train.ok, "训练 2 人成功")
	check(int(train.costs.food) == 8 and int(train.costs.wood) == 4, "训练成本 2×(粮4+木2)")
	check((train.facts as Array).has("soldiers_trained:2"), "训练产生事实")
	var over := b.train_plan(_ctx(5), 2)
	check(not over.ok and over.problem_code == "E_CAPACITY", "超出军营容量被拒")
	var poor := b.train_plan(_ctx(0, 0, 3, 40), 2)
	check(not poor.ok and poor.problem_code == "E_INSUFFICIENT", "粮不足被拒")

	# 维持：在役 + 驻军都要吃粮
	var upkeep := b.monthly_upkeep(_ctx(3))
	check(int(upkeep.soldiers) == 3 and int(upkeep.costs.food) == 3, "3 名士兵每月 3 粮")
	var upkeep2_ctx := _ctx(3)
	upkeep2_ctx.garrison = 2
	check(int(b.monthly_upkeep(upkeep2_ctx).costs.food) == 5, "含驻军共 5 人 = 5 粮")

	# 伤兵登记与治疗
	var w := b.register_wounded(_ctx(), 2)
	check(w.ok and int(w.wounded) == 2 and int(w.heal_months) == 2, "登记 2 名伤兵，治疗 2 个月")
	var full := b.register_wounded(_ctx(0, 4), 1)
	check(not full.ok and full.problem_code == "E_CAPACITY", "医馆容量满被拒")
	var heal := b.heal_plan(_ctx(0, 2), 2)
	check(heal.ok and int(heal.costs.food) == 4 and int(heal.costs.wood) == 2, "治疗 2 人 = 粮4 木2")
	var no_wounded := b.heal_plan(_ctx(0, 0), 1)
	check(not no_wounded.ok and no_wounded.problem_code == "E_NO_WOUNDED", "无伤兵不能治疗")

	# 月推进：1 个月未愈，2 个月返岗
	var t1 := b.tick_wounds(_ctx(0, 2), 1)
	check(int(t1.recovered) == 0 and int(t1.remaining) == 2 and int(t1.months_done) == 1, "1 月未愈")
	var t2 := b.tick_wounds(_ctx(0, 2), 2)
	check(int(t2.recovered) == 2 and int(t2.remaining) == 0, "2 月返岗 2 人")
	var t3 := b.tick_wounds(_ctx(0, 2), 3)
	check(int(t3.recovered) == 2 and int(t3.months_done) == 2, "超时不重复计时")

	# 收益/代价对照：4 人 12 个月维持 48 粮；训练一次性粮 16 木 8
	var cb := b.cost_benefit(_ctx(), 4, 12)
	check(int(cb.food_upkeep_over_months) == 48, "4 人 12 月维持 48 粮")
	check(int(cb.train_cost_total.food) == 16 and int(cb.train_cost_total.wood) == 8, "训练 4 人一次性 16 粮 8 木")
	check(int(cb.casualty_reduction_percent) == 10, "军营降低伤亡 10%")

	print("T3-05 barracks: %d checks, %d failures" % [checks, failures])
	quit(1 if failures > 0 else 0)
