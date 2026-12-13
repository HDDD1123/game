extends RefCounted
## 任务3 T3-04（2.1）：生产建筑接线（粮仓/集市/水车/瞭望塔）。
## 纯计算：读目录里的 production 参数 + 上下文已建成建筑，汇总为可直接消费的效果；
## 不改 Kingdom、不写文件、不随机。真正的扣费/增粮由 DSH2 核心执行。

const Catalog = preload("res://core/content/content_catalog.gd")

var _catalog: RefCounted = null

const BASE_FOOD_CAPACITY := 60
const DROUGHT_POINTS_CAP := 40

func _data() -> Dictionary:
	if _catalog == null:
		_catalog = Catalog.new()
	return _catalog.catalog()

func _production(building_id: String) -> Dictionary:
	for building in _data().get("buildings", []):
		if String((building as Dictionary).get("id", "")) != building_id:
			continue
		var production = building.get("production", null)
		return production if typeof(production) == TYPE_DICTIONARY else {}
	return {}

func owned(context: Dictionary) -> Array:
	var list = context.get("buildings", [])
	return list if typeof(list) == TYPE_ARRAY else []

## 汇总所有已建成生产建筑的效果。
func contributions(context: Dictionary) -> Dictionary:
	var result := {
		"food_capacity": BASE_FOOD_CAPACITY,
		"food_capacity_bonus": 0,
		"drought_resist_points": 0,
		"growth_percent": 0,
		"trade_quota_delta": 0,
		"trade_fee_delta": 0,
		"warning_months": 0,
		"defense_flat": 0,
		"source_buildings": [],
	}
	var seen: Dictionary = {}
	for building_id in owned(context):
		var key := String(building_id)
		if seen.has(key):
			continue
		seen[key] = true
		var cfg: Dictionary = _production(key)
		if cfg.is_empty():
			continue
		result.source_buildings.append(String(building_id))
		result.food_capacity_bonus += int(cfg.get("food_capacity_bonus", 0))
		result.drought_resist_points += int(cfg.get("drought_resist_points", 0))
		result.growth_percent += int(cfg.get("growth_percent", 0))
		result.trade_quota_delta += int(cfg.get("trade_quota_delta", 0))
		result.trade_fee_delta += int(cfg.get("trade_fee_delta", 0))
		result.warning_months = maxi(int(result.warning_months), int(cfg.get("warning_months", 0)))
		result.defense_flat += int(cfg.get("defense_flat", 0))
	result.drought_resist_points = mini(int(result.drought_resist_points), DROUGHT_POINTS_CAP)
	result.food_capacity = BASE_FOOD_CAPACITY + int(result.food_capacity_bonus)
	return result

## 粮食库存上限：超出部分由核心决定如何处理（本轮只给上限）。
func food_capacity(context: Dictionary) -> int:
	return int(contributions(context).food_capacity)

## 交易参数：以商栈为基准，叠加集市的额度与手续费。
func trade_config(context: Dictionary, trading_post_config: Dictionary) -> Dictionary:
	var cfg: Dictionary = trading_post_config.duplicate(true)
	var contrib := contributions(context)
	cfg["monthly_units"] = int(cfg.get("monthly_units", 0)) + int(contrib.trade_quota_delta)
	cfg["fee_percent"] = maxi(0, int(cfg.get("fee_percent", 0)) + int(contrib.trade_fee_delta))
	return cfg

## 自然生长倍率（水车等）：1.0 为基准。
func growth_multiplier(context: Dictionary) -> float:
	return 1.0 + float(contributions(context).growth_percent) / 100.0

## 侦察与预警：瞭望塔提前 1 个月，防御 +1。
func scout_report(context: Dictionary) -> Dictionary:
	var contrib := contributions(context)
	return {
		"warning_months": int(contrib.warning_months),
		"defense_flat": int(contrib.defense_flat),
		"has_watchtower": owned(context).has("watchtower"),
	}
