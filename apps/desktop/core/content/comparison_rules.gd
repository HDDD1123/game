extends RefCounted
## 任务3 T3-20（2.1）：六职数值对照（有/无委任、不同性格、撤回）。
## 纯计算：基于 talent_rules 的效果数值，给出 12 个月的绝对收益与机会成本。
## 不修改 Kingdom、不写文件、不随机；真实结算由 DSH2 执行。

const Talents = preload("res://core/content/talent_rules.gd")

func _talents() -> RefCounted:
	return Talents.new()

## 农务官：每月代收批数 → 12 个月粮食；代价是占用一个岗位。
func steward(context: Dictionary, personality: String = "diligent", months: int = 12) -> Dictionary:
	var effect: Dictionary = _talents().effect_for("steward", personality)
	var batches := int(effect.get("auto_harvest_batches", 0))
	var batch_food := int(context.get("batch_food", 12))
	var food := batches * batch_food * months
	return {"talent": "steward", "personality": personality, "batches_per_month": batches,
		"food_gain": food, "opportunity_cost": "占 farm_steward 岗位（不能同时驻军）"}

## 厨师：每月添粮 vs 每月耗木。
func cook(context: Dictionary, personality: String = "diligent", months: int = 12) -> Dictionary:
	var effect: Dictionary = _talents().effect_for("cook", personality)
	var food := int(effect.get("food_per_month", 0)) * months
	var wood := int(effect.get("wood_cost_per_month", 0)) * months
	return {"talent": "cook", "personality": personality, "food_gain": food, "wood_cost": wood,
		"net_food": food, "opportunity_cost": "占 kitchen 岗位"}

## 将军：按性格给出伤亡减免与战利品比例变化。
func general(context: Dictionary, personality: String = "prudent", months: int = 12) -> Dictionary:
	var effect: Dictionary = _talents().effect_for("general", personality)
	var base_losses := int(context.get("soldier_losses", 10))
	var reduction := int(effect.get("casualty_reduction_percent", 0))
	var loot := int(effect.get("loot_percent", 0))
	return {"talent": "general", "personality": personality,
		"soldiers_saved": int(floor(float(base_losses) * float(reduction) / 100.0)),
		"loot_percent": loot, "attack_flat": int(effect.get("attack_flat", 0)),
		"opportunity_cost": "勇猛换攻击但伤亡更高" if personality == "brave" else "占 expedition_general 岗位"}

## 斥候：提前预警减少的损失按单次袭击上限估算。
func scout(context: Dictionary, personality: String = "prudent", months: int = 12) -> Dictionary:
	var effect: Dictionary = _talents().effect_for("scout", personality)
	var warning := int(effect.get("warning_months", 0))
	var loss_cap_food := int(context.get("loss_cap_food", 8))
	var avoided := mini(warning, 1) * loss_cap_food
	return {"talent": "scout", "personality": personality, "warning_months": warning,
		"food_saved": avoided, "opportunity_cost": "占 patrol 岗位"}

## 铁匠：装备矿耗折扣 → 12 个月节矿。
func smith(context: Dictionary, personality: String = "diligent", months: int = 12) -> Dictionary:
	var effect: Dictionary = _talents().effect_for("smith", personality)
	var discount := int(effect.get("equipment_discount_percent", 0))
	var ore_per_gear := int(context.get("ore_per_gear", 5))
	var saved := int(floor(float(ore_per_gear) * float(discount) / 100.0)) * maxi(1, months / 3)
	return {"talent": "smith", "personality": personality, "discount_percent": discount,
		"ore_saved": saved, "opportunity_cost": "占 forge 岗位"}

## 学者：每 10 月研究点。
func scholar(context: Dictionary, personality: String = "prudent", months: int = 12) -> Dictionary:
	var effect: Dictionary = _talents().effect_for("scholar", personality)
	var points := int(effect.get("free_skill_points_per_10_months", 0)) * (months / 10)
	return {"talent": "scholar", "personality": personality, "points": points,
		"opportunity_cost": "占 library 岗位，不产生粮木"}

## 汇总表：同一初始条件下 6 职业 × 4 性格的绝对收益。
func compare_all(context: Dictionary, months: int = 12) -> Array:
	var rows: Array = []
	var personalities := ["prudent", "brave", "greedy", "diligent"]
	for personality in personalities:
		rows.append(steward(context, personality, months))
		rows.append(cook(context, personality, months))
		rows.append(general(context, personality, months))
		rows.append(scout(context, personality, months))
		rows.append(smith(context, personality, months))
		rows.append(scholar(context, personality, months))
	return rows

## 有/无委任的总收益差（用于 T3-20 的"对照"要求）。
func with_without(context: Dictionary, talent_id: String, personality: String, months: int = 12) -> Dictionary:
	match talent_id:
		"steward":
			var with_plan := steward(context, personality, months)
			return {"with": int(with_plan.food_gain), "without": 0, "delta": int(with_plan.food_gain), "unit": "food"}
		"cook":
			var with_cook := cook(context, personality, months)
			return {"with": int(with_cook.food_gain), "without": 0, "delta": int(with_cook.food_gain), "unit": "food"}
		"smith":
			var with_smith := smith(context, personality, months)
			return {"with": int(with_smith.ore_saved), "without": 0, "delta": int(with_smith.ore_saved), "unit": "ore"}
		"scholar":
			var with_scholar := scholar(context, personality, months)
			return {"with": int(with_scholar.points), "without": 0, "delta": int(with_scholar.points), "unit": "points"}
		"scout":
			var with_scout := scout(context, personality, months)
			return {"with": int(with_scout.food_saved), "without": 0, "delta": int(with_scout.food_saved), "unit": "food"}
		"general":
			var with_general := general(context, personality, months)
			return {"with": int(with_general.soldiers_saved), "without": 0, "delta": int(with_general.soldiers_saved), "unit": "soldiers"}
	return {"with": 0, "without": 0, "delta": 0, "unit": "unknown"}
