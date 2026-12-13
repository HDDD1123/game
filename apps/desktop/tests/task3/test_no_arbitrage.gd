extends SceneTree
## 任务3 T3-23（2.1）：无套利与止损（反向交易/重复领取/清剿冷却/危机恢复）。
## 运行：godot --headless --path apps/desktop --script res://tests/task3/test_no_arbitrage.gd

const TradeRules = preload("res://core/content/trade_rules.gd")
const Inherit = preload("res://core/content/inheritance_rules.gd")
const Threat = preload("res://core/content/threat_rules.gd")

var checks: int = 0
var failures: int = 0

func check(condition: bool, label: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		printerr("FAIL: " + label)

func _trade_ctx() -> Dictionary:
	return {"resources": {"food": 40, "wood": 60, "ore": 12, "population": 12},
		"buildings": ["trading_post"], "trade_used_this_month": 0}

func _threat_ctx(months: int = 6) -> Dictionary:
	return {"threat": {"ruins": {"months_since_clear": months, "months_since_response": 999},
		"mine": {"months_since_clear": 0, "months_since_response": 999}},
		"available_troops": 6, "resources": {"food": 40, "wood": 40, "ore": 10, "population": 14}}

func _initialize() -> void:
	var trade := TradeRules.new()
	var h := Inherit.new()
	var threat := Threat.new()

	# 反向交易必亏（往返）
	var loss := trade.loss_counterexample(_trade_ctx())
	check(not bool(loss.profitable), "买粮再卖木往返不赚钱")
	check(is_equal_approx(float(loss.notes.food_unit_cost_wood), 3.6), "买粮 3.6 木/单位")
	check(is_equal_approx(float(loss.notes.wood_unit_yield_food), 0.8), "卖木 0.8 粮/单位")

	# 额度限制阻止无限倒买
	var over := trade.quote("food", 2, {"resources": {"food": 40, "wood": 60}, "buildings": ["trading_post"], "trade_used_this_month": 5})
	check(not over.ok and over.problem_code == "E_TRADE_LIMIT", "超额交易被拒（不能刷额度）")

	# 继承重复领取
	var legacy := h.legacy_from({"food": 300, "wood": 200, "ore": 100})
	var first := h.claim("a", "b", [], legacy)
	var second := h.claim("a", "b", [String(first.receipt)], legacy)
	check(first.ok and not second.ok and second.problem_code == "E_ALREADY_CLAIMED", "同一份遗产不能领两次")
	check(int(first.granted.food) == 30 and int(first.granted.ore) == 8, "遗产受封顶")

	# 清剿冷却：刚响应后不能再响应
	var fresh := _threat_ctx(6)
	fresh.threat.ruins.months_since_response = 1
	check(not bool(threat.site_status(fresh, "ruins").cooldown_ready), "清剿后 4 月内冷却")
	var settled := threat.resolve_attack(_threat_ctx(6), "ruins", "clear")
	check(int(settled.threat.ruins.months_since_clear) == 0, "清剿重置计时（不会立刻再被袭）")

	# 危机恢复：魔王胜利降级，产出回升
	var before := int(threat.boss_stage(2).production_percent)
	var after := int(threat.boss_stage(threat.boss_win(2)).production_percent)
	check(after > before, "打赢后产出从 80% 回升到 90%")
	check(threat.boss_win(0) == 0, "危机不会降到负值")

	print("T3-23 no-arbitrage: %d checks, %d failures" % [checks, failures])
	quit(1 if failures > 0 else 0)
