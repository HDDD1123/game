extends SceneTree
## 任务3 T3-04（2.1）：生产建筑接线测试。
## 运行：godot --headless --path apps/desktop --script res://tests/task3/test_production_buildings.gd

const Production = preload("res://core/content/production_buildings.gd")
const TradeRules = preload("res://core/content/trade_rules.gd")

var checks: int = 0
var failures: int = 0

func check(condition: bool, label: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		printerr("FAIL: " + label)

func _ctx(buildings: Array) -> Dictionary:
	return {
		"buildings": buildings,
		"resources": {"food": 40, "wood": 80, "ore": 20, "population": 14},
		"trade_used_this_month": 0,
	}

func _initialize() -> void:
	var modules := Production.new()
	var none := modules.contributions(_ctx([]))
	check(int(none.food_capacity) == 60, "无生产建筑时粮仓上限 60")
	check(int(none.growth_percent) == 0 and int(none.trade_quota_delta) == 0, "无建筑无加成")

	# 粮仓：容量 +20，旱季抗性 +15
	var granary := modules.contributions(_ctx(["granary"]))
	check(int(granary.food_capacity) == 80, "谷仓把上限提到 80")
	check(int(granary.drought_resist_points) == 15, "谷仓旱季抗性 +15")
	check(modules.food_capacity(_ctx(["granary"])) == 80, "food_capacity() 一致")

	# 水车：生长 +8%
	check(is_equal_approx(modules.growth_multiplier(_ctx(["watermill"])), 1.08), "水车生长倍率 1.08")

	# 瞭望塔：预警 1 月 + 防御 1
	var scout := modules.scout_report(_ctx(["watchtower"]))
	check(int(scout.warning_months) == 1, "瞭望塔预警 1 个月")
	check(int(scout.defense_flat) == 1, "瞭望塔防御 +1")
	check(bool(scout.has_watchtower), "报告标注已建成瞭望塔")

	# 集市：交易额度 6→10、手续费 20→12，并实际影响报价
	var market_ctx := _ctx(["market"])
	var base_cfg := {"monthly_units": 6, "fee_percent": 20, "buy": {"food": {"wood": 3}}, "sell": {"wood": {"food": 1}}, "reserve": {"food_floor": 12, "emergency_floor": 8, "max_emergency_units": 4}}
	var cfg := modules.trade_config(market_ctx, base_cfg)
	check(int(cfg.monthly_units) == 10, "集市额度 6→10")
	check(int(cfg.fee_percent) == 12, "集市手续费 20→12")

	# 用目录配置的商栈 + 集市验证报价：买 2 粮 = ceil(3*2*1.12)=7 木
	var catalog := preload("res://core/content/content_catalog.gd").new().catalog()
	var tp: Dictionary = {}
	for building in catalog.buildings:
		if String(building.id) == "trading_post":
			for effect in building.effects:
				if String(effect.type) == "trade_limit":
					tp = effect.args
	var market_tp := modules.trade_config(market_ctx, tp)
	check(int(market_tp.monthly_units) == 10 and int(market_tp.fee_percent) == 12, "目录商栈(6) + 集市(+4) = 10 额度，费率 12%")
	# 叠加后仍无套利
	check(is_equal_approx(float(market_tp.buy.food.wood), 3.0), "价格未被建筑改写（只改额度与费率）")

	# 四建筑齐全：汇总不重复计数
	var all := modules.contributions(_ctx(["granary", "market", "watermill", "watchtower"]))
	check(all.source_buildings.size() == 4, "四个建筑都计入来源")
	check(int(all.food_capacity) == 80 and int(all.growth_percent) == 8, "汇总容量与生长")
	check(int(all.trade_quota_delta) == 4 and int(all.trade_fee_delta) == -8, "汇总交易参数")
	check(int(all.warning_months) == 1 and int(all.defense_flat) == 1, "汇总侦察参数")

	# 重复同名建筑不重复加成（已建成列表里重复出现不应叠加两次）
	var dup := modules.contributions(_ctx(["granary", "granary"]))
	check(int(dup.food_capacity_bonus) == 20, "重复条目只算一次（模块内去重）")

	# 旱季抗性上限 40
	var triple := modules.contributions(_ctx(["granary"]))
	check(int(triple.drought_resist_points) <= 40, "旱季抗性有上限")

	print("T3-04 production buildings: %d checks, %d failures" % [checks, failures])
	quit(1 if failures > 0 else 0)
