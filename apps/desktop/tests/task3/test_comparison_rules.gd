extends SceneTree
## 任务3 T3-20（2.1）：六职数值对照测试。
## 运行：godot --headless --path apps/desktop --script res://tests/task3/test_comparison_rules.gd

const Comparison = preload("res://core/content/comparison_rules.gd")

var checks: int = 0
var failures: int = 0

func check(condition: bool, label: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		printerr("FAIL: " + label)

func _ctx() -> Dictionary:
	return {"batch_food": 12, "soldier_losses": 10, "loss_cap_food": 8, "ore_per_gear": 5}

func _initialize() -> void:
	var c := Comparison.new()

	# 农务官：尽责 2 批 × 12 粮 × 12 月 = 288
	var steward := c.steward(_ctx(), "diligent", 12)
	check(int(steward.batches_per_month) == 2 and int(steward.food_gain) == 288, "农务官(尽责)12 月 +288 粮")
	var lazy := c.steward(_ctx(), "greedy", 12)
	check(int(lazy.food_gain) == 144, "农务官(贪利)12 月 +144 粮")

	# 厨师
	var cook := c.cook(_ctx(), "greedy", 12)
	check(int(cook.food_gain) == 12 and int(cook.wood_cost) == 12, "贪利厨师 +12 粮 -12 木")

	# 将军：谨慎救 1.5→1 人（10×15%），勇猛加攻击
	var prudent := c.general(_ctx(), "prudent", 12)
	check(int(prudent.soldiers_saved) == 1, "谨慎将军每 10 伤亡救 1 人")
	var brave := c.general(_ctx(), "brave", 12)
	check(int(brave.attack_flat) == 2, "勇猛将军 +2 攻击")

	# 斥候：预警月数
	check(int(c.scout(_ctx(), "prudent", 12).warning_months) == 3, "谨慎斥候预警 3 月")
	check(int(c.scout(_ctx(), "prudent", 12).food_saved) == 8, "预警按上限省 8 粮")

	# 铁匠：-15% × 5 矿 × 4 次 = 节 0 矿（floor(0.75)=0）→ 校验真实取整行为
	var smith := c.smith(_ctx(), "diligent", 12)
	check(int(smith.ore_saved) == 0, "单次折扣取整后不足 1 矿（暴露数值偏小）")
	var big := c.smith({"ore_per_gear": 40}, "diligent", 12)
	check(int(big.ore_saved) == 24, "矿耗 40 时 12 月节 24 矿")

	# 学者：每 10 月 1 点 → 12 月 1 点
	check(int(c.scholar(_ctx(), "prudent", 12).points) == 1, "学者 12 月 +1 技能点")

	# 12 个月 × 6 职业 × 4 性格 = 24 行
	check(c.compare_all(_ctx(), 12).size() == 24, "对照表 24 行")

	# 有/无委任
	check(int(c.with_without(_ctx(), "steward", "diligent", 12).delta) == 288, "农务官有/无对照差 288")
	check(int(c.with_without(_ctx(), "scholar", "prudent", 12).delta) == 1, "学者有/无对照差 1 点")

	print("T3-20 comparison: %d checks, %d failures" % [checks, failures])
	quit(1 if failures > 0 else 0)
