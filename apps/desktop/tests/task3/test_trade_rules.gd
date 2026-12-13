extends SceneTree
## 任务3 T3-02（2.1）：粮贸规则测试。
## 运行：godot --headless --path apps/desktop --script res://tests/task3/test_trade_rules.gd

const TradeRules = preload("res://core/content/trade_rules.gd")

var checks: int = 0
var failures: int = 0

func check(condition: bool, label: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		printerr("FAIL: " + label)

func _ctx(food: int = 40, wood: int = 60, used: int = 0, built: bool = true) -> Dictionary:
	return {
		"resources": {"food": food, "wood": wood, "ore": 12, "population": 12},
		"buildings": ["trading_post"] if built else [],
		"trade_used_this_month": used,
	}

func _initialize() -> void:
	var rules := TradeRules.new()

	# 基础报价：买 2 粮 = 3×2×1.2 = 7.2 → 8 木；额度 6-2=4
	var buy: Dictionary = rules.quote("food", 2, _ctx())
	check(buy.ok, "买 2 粮报价成功")
	check(int(buy.costs.wood) == 8, "买 2 粮需 8 木（向上取整）")
	check(int(buy.gains.food) == 2, "得到 2 粮")
	check(int(buy.quota_left) == 4, "剩余额度 4/6")
	check(int(buy.fee_percent) == 20, "手续费 20%")

	# 卖出：卖 2 木 = 2×1×0.8 = 1.6 → 1 粮（向下取整）
	var sell: Dictionary = rules.quote("wood", 2, _ctx())
	check(sell.ok and int(sell.gains.food) == 1 and int(sell.costs.wood) == 2, "卖 2 木换 1 粮")

	# 额度耗尽
	var over: Dictionary = rules.quote("food", 2, _ctx(40, 60, 5))
	check(not over.ok and over.problem_code == "E_TRADE_LIMIT", "超额被拒 E_TRADE_LIMIT")

	# 木材不足
	var poor: Dictionary = rules.quote("food", 5, _ctx(40, 5))
	check(not poor.ok and poor.problem_code == "E_INSUFFICIENT", "木材不足被拒")

	# 未建商栈
	var no_building := rules.quote("food", 1, _ctx(40, 60, 0, false))
	check(not no_building.ok and no_building.problem_code == "E_MISSING_BUILDING", "无商栈不能交易")

	# 亏损反例：买粮 3.6 木/粮，卖木 0.4 粮/木 → 往返必亏
	var loss := rules.loss_counterexample(_ctx())
	check(is_equal_approx(float(loss.notes.food_unit_cost_wood), 3.6), "买粮单位成本 3.6 木")
	check(is_equal_approx(float(loss.notes.wood_unit_yield_food), 0.8), "卖木单位收益 0.8 粮")
	check(not bool(loss.profitable), "反例标注为不划算")

	# 备荒状态与紧急购粮
	var low := rules.reserve_state(_ctx(5))
	check(bool(low.emergency), "粮 5 低于紧急阈值 8")
	check(bool(low.below_floor), "粮 5 低于备荒线 12")
	var plan: Dictionary = rules.emergency_plan("food", _ctx(5, 60))
	check(bool(plan.needed) and int(plan.quantity) == 4, "紧急购粮上限 4 单位")
	check(bool(plan.quote.ok), "紧急购粮报价可用")
	var no_quota := rules.emergency_plan("food", _ctx(5, 60, 6))
	check(int(no_quota.quantity) == 0, "额度用尽时不建议紧急购粮")

	# 正常粮仓不触发紧急
	var ok_state := rules.reserve_state(_ctx(40))
	check(not bool(ok_state.emergency), "粮 40 不触发紧急")

	# 旱季回放（纯报价层）：6→8 月每月买 2 粮，验证额度与净成本
	var replay_ctx := _ctx(10, 90)
	var total_wood := 0
	var months := 0
	for month in 3:
		var q: Dictionary = rules.quote("food", 2, replay_ctx)
		check(q.ok, "旱季第 %d 月买粮成功" % (month + 1))
		total_wood += int(q.costs.wood)
		months += 1
		replay_ctx.resources.food = int(replay_ctx.resources.food) + 2
		replay_ctx.resources.wood = int(replay_ctx.resources.wood) - int(q.costs.wood)
		replay_ctx.trade_used_this_month = int(replay_ctx.trade_used_this_month) + 2
		if replay_ctx.trade_used_this_month >= 6:
			replay_ctx.trade_used_this_month = 0  # 跨月重置（由核心在月界执行）
	check(months == 3, "旱季回放跑满 3 个月")
	check(total_wood == 24, "三个月共花 24 木（8×3）")
	check(int(replay_ctx.resources.food) == 16, "粮从 10 涨到 16")

	print("T3-02 trade rules: %d checks, %d failures" % [checks, failures])
	quit(1 if failures > 0 else 0)
